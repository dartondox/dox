// Linux libc through dart:ffi. Only the calls the server needs.
//
// Leaf calls (isLeaf: true) never block: the sockets are non-blocking and
// epoll_wait gets a timeout of 0. They take Dart typed data
// (`Uint8List.address`), so the kernel reads and writes Dart memory
// during the one call, and no byte is copied to native memory. The one
// blocking call, [epollWaitBlocking], is not a leaf call: the isolate
// that makes it lets the VM run GC while it waits.
//
// Linux and macOS. The numbers are the same on x86_64 and arm64 Linux
// (asm-generic), except the layout of `struct epoll_event` (see
// [eventSize]). macOS has its own numbers and structs: the finals below
// pick them. The readiness API (epoll or kqueue) is in poller.dart.
import 'dart:ffi';
import 'dart:typed_data';

/// true on macOS (BSD sockets and kqueue), else Linux
final bool isMac =
    Abi.current() == Abi.macosArm64 || Abi.current() == Abi.macosX64;

const int afInet = 2;
final int afInet6 = isMac ? 30 : 10;
const int sockStream = 1;

/// socket type flags: Linux only (macOS sets them with fcntl, see
/// [nonBlocking])
final int sockNonBlock = isMac ? 0 : 0x800;
final int sockCloExec = isMac ? 0 : 0x80000;
final int solSocket = isMac ? 0xffff : 1;
final int soReuseAddr = isMac ? 4 : 2;
final int soReusePort = isMac ? 0x200 : 15;
const int ipprotoTcp = 6;
const int tcpNoDelay = 1;
const int ipprotoIpv6 = 41;
final int ipv6V6Only = isMac ? 27 : 26;

/// the readiness bits of the server (epoll's numbers; kqueue's events are
/// turned into them)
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
const int eIntr = 4;
const int eNotDir = 20;
const int oRdOnly = 0;
final int oCloExec = isMac ? 0x1000000 : 0x80000;

/// `struct stat`: 144 bytes on x86_64 Linux, 128 on arm64 Linux, 144 on
/// macOS. Only the low 16 bits of the mode are read.
const int statSize = 144;
final int statModeAt = isMac ? 4 : (Abi.current() == Abi.linuxX64 ? 24 : 16);
final int statSizeAt = isMac ? 96 : 48;
final int statMtimeAt = isMac ? 48 : 88;
final int eAgain = isMac ? 35 : 11;
const int eMFile = 24;
const int eNFile = 23;

/// macOS has no MSG_NOSIGNAL: SO_NOSIGPIPE is set on each socket
final int msgNoSignal = isMac ? 0 : 0x4000;
const int shutWr = 1;

/// `struct epoll_event` is packed on x86_64 (12 bytes, data at byte 4) and
/// naturally aligned elsewhere (16 bytes, data at byte 8). The server
/// keeps the fd in the low 32 bits of the data.
final bool _packed = Abi.current() == Abi.linuxX64;
final int eventSize = _packed ? 12 : 16;
final int eventDataAt = _packed ? 4 : 8;

/// true on Linux
bool get isLinux =>
    Abi.current() == Abi.linuxX64 ||
    Abi.current() == Abi.linuxArm64 ||
    Abi.current() == Abi.linuxRiscv64;

/// true where the server runs: Linux (epoll) and macOS (kqueue)
bool get isSupported => isLinux || isMac;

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
void setEvent(Uint8List buf, int events, int fd) {
  ByteData d = ByteData.sublistView(buf);
  d.setUint32(0, events, Endian.host);
  d.setUint32(4, 0, Endian.host);
  d.setInt32(eventDataAt, fd, Endian.host);
  d.setUint32(eventDataAt + 4, 0, Endian.host);
}

@Native<Int32 Function(Int32, Int32, Int32)>(symbol: 'socket', isLeaf: true)
external int socket(int domain, int type, int protocol);

@Native<Int32 Function(Int32, Int32, Int32, Pointer<Uint8>, Uint32)>(
  symbol: 'setsockopt',
  isLeaf: true,
)
external int setsockopt(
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
external int bind(int fd, Pointer<Uint8> address, int length);

@Native<Int32 Function(Int32, Int32)>(symbol: 'listen', isLeaf: true)
external int listen(int fd, int backlog);

@Native<Int32 Function(Int32, Pointer<Uint8>, Pointer<Uint32>)>(
  symbol: 'getsockname',
  isLeaf: true,
)
external int getsockname(int fd, Pointer<Uint8> address, Pointer<Uint32> len);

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
external int recv(int fd, Pointer<Uint8> buf, int length, int flags);

@Native<IntPtr Function(Int32, Pointer<Uint8>, Size, Int32)>(
  symbol: 'send',
  isLeaf: true,
)
external int send(int fd, Pointer<Uint8> buf, int length, int flags);

@Native<IntPtr Function(Int32, Pointer<Uint8>, Size)>(
  symbol: 'write',
  isLeaf: true,
)
external int write(int fd, Pointer<Uint8> buf, int length);

/// A socket closes at once (no SO_LINGER is set), so a leaf call is fine.
@Native<Int32 Function(Int32)>(symbol: 'close', isLeaf: true)
external int close(int fd);

@Native<Int32 Function(Int32, Int32)>(symbol: 'shutdown', isLeaf: true)
external int shutdown(int fd, int how);

/// Opens a file. A leaf call: like nginx, a disk call blocks the isolate
/// for its time (a page cache hit is a few microseconds). [path] ends
/// with a 0 byte.
@Native<Int32 Function(Pointer<Uint8>, Int32)>(symbol: 'open', isLeaf: true)
external int open(Pointer<Uint8> path, int flags);

@Native<Int32 Function(Int32, Pointer<Uint8>)>(symbol: 'fstat', isLeaf: true)
external int fstat(int fd, Pointer<Uint8> stat);

@Native<IntPtr Function(Int32, Pointer<Uint8>, Size, Int64)>(
  symbol: 'pread',
  isLeaf: true,
)
external int pread(int fd, Pointer<Uint8> buf, int count, int offset);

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
external int _fcntl(int fd, int cmd, int arg);

/// macOS: O_NONBLOCK and FD_CLOEXEC on [fd] (Linux sets them at creation)
void nonBlocking(int fd) {
  if (!isMac) return;
  _fcntl(fd, 4, 0x4); // F_SETFL O_NONBLOCK
  _fcntl(fd, 2, 1); // F_SETFD FD_CLOEXEC
}

final Uint8List _one = Uint8List(4)..[0] = 1;

/// A new client, non-blocking: its fd, or -1 and [errno].
int accept(int fd, Uint8List address, Uint32List len) {
  if (!isMac) {
    return _accept4(
      fd,
      address.address,
      len.address,
      sockNonBlock | sockCloExec,
    );
  }
  int client = _accept(fd, address.address, len.address);
  if (client < 0) return client;
  nonBlocking(client);
  // no SIGPIPE on a send to a closed socket
  setsockopt(client, solSocket, 0x1022, _one.address, 4); // SO_NOSIGPIPE
  return client;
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

/// The blocking wait of the waker isolate. Not a leaf call: the VM runs
/// GC (and the other isolates) while it waits. [events] is native memory.
@Native<Int32 Function(Int32, Pointer<Uint8>, Int32, Int32)>(
  symbol: 'epoll_wait',
)
external int epollWaitBlocking(
  int epfd,
  Pointer<Uint8> events,
  int max,
  int ms,
);

@Native<Int32 Function(Uint32, Int32)>(symbol: 'eventfd', isLeaf: true)
external int eventfd(int initval, int flags);

@Native<Pointer<Int32> Function()>(symbol: '__errno_location', isLeaf: true)
external Pointer<Int32> _errnoLocation();

@Native<Pointer<Int32> Function()>(symbol: '__error', isLeaf: true)
external Pointer<Int32> _errorMac();

/// errno of the last failed call. Read it right after the call: leaf calls
/// do not leave Dart, so nothing in between sets it. (Not cached: errno is
/// per thread, and an isolate may move to another thread.)
int errno() => (isMac ? _errorMac() : _errnoLocation()).value;

@Native<Int32 Function(Pointer<Uint8>, Pointer<Uint8>, Int32)>(symbol: 'setenv')
external int setenv(Pointer<Uint8> name, Pointer<Uint8> value, int overwrite);

@Native<Pointer<Uint8> Function(Pointer<Uint8>)>(symbol: 'getenv')
external Pointer<Uint8> getenv(Pointer<Uint8> name);
