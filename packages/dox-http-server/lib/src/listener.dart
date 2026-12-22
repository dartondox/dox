import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/open_fds.dart';

typedef ListenerParts = ({
  int fd,
  int port,
  String key,
  int view,
  int mapping,
  int event,
});

/// Windows: one listening socket for all servers of the process on one
/// address and port. Windows has no `SO_REUSEPORT`, but a SOCKET is valid
/// in every thread of the process, so each isolate (also in other isolate
/// groups) puts the same socket in its own WSAPoll list and calls
/// `accept`; the ones that lose the race get WSAEWOULDBLOCK.
///
/// `WSAEventSelect` keeps one event per socket (a second call replaces
/// the first), so the socket sets one named auto-reset accept event that
/// every server's waker waits on: one idle server wakes per new client.
/// A server that takes no clients (maxConnections, closed) passes a wake
/// on ([giveBack]).
///
/// The socket, a count of its servers, the port and the socket's own
/// handle to the accept event live in a named file mapping; a named mutex
/// makes exactly one server create the socket. The last server to close
/// closes the socket and that handle.
final class SharedListener {
  SharedListener._ofParts(ListenerParts parts)
    : this._(
        parts.fd,
        parts.port,
        parts.key,
        Pointer<Int64>.fromAddress(parts.view),
        parts.mapping,
        parts.event,
      );

  SharedListener._(
    this.fd,
    this.port,
    this._key,
    this._view,
    this._mapping,
    this.event,
  );

  /// the listening socket
  final int fd;

  /// the bound port
  final int port;

  final String _key;

  /// socket 0, servers 8, port 16, the socket's event handle 24, kind 32
  /// (1 HTTP, 2 HTTPS) (64-bit each)
  Pointer<Int64> _view;

  /// the mapping's handle: open while this server runs, so the next bind
  /// finds the mapping by its name (a view alone does not keep the name)
  final int _mapping;

  /// this server's handle to the accept event
  final int event;

  /// For the waker, when the isolate ends with no [release].
  void Function() get cleanUp => _cleanUp((
    fd: fd,
    port: port,
    key: _key,
    view: _view.address,
    mapping: _mapping,
    event: event,
  ));

  /// A function for another isolate: it holds only [parts].
  static void Function() _cleanUp(ListenerParts parts) =>
      () => SharedListener._ofParts(parts)
        ..release()
        ..giveBack(close: true);

  /// a new handle to the accept event, for the waker (it closes it)
  int wakerEvent() => c.namedEvent('${_key}_accept');

  /// more than one server takes clients from the socket now (read without
  /// the lock: a stale count only moves one accept)
  bool get shared => _view != nullptr && _view[1] > 1;

  static String _lockName() => 'Local\\DOX_LISTEN_LOCK_$pid';

  /// The socket of [ip] (null: all interfaces) and [port] in this
  /// process, made by [create] when no server has it. A server with [tls]
  /// does not join one without it, nor the reverse: a bind error, like a
  /// port that another process holds.
  static SharedListener open(
    InternetAddress? ip,
    int port,
    int backlog,
    bool tls,
    ({int fd, int port}) Function(InternetAddress?, int, int) create,
  ) {
    // the session namespace: the pid keeps other processes out
    String key = 'Local\\DOX_LISTEN_${pid}_${ip?.address ?? '*'}_$port';
    // every isolate, also one that only joins (see c.startup)
    c.startup();
    int mutex = c.lock(_lockName());
    ({Pointer<Int64> view, int handle})? shared;
    int event = 0;
    try {
      shared = c.sharedMemory('${key}_map', 40);
      if (shared == null) {
        throw SocketException('dox_http_server: no shared memory for $key');
      }
      Pointer<Int64> view = shared.view;
      event = c.namedEvent('${key}_accept');
      if (event == 0) {
        throw SocketException('dox_http_server: no accept event for $key');
      }
      int kind = tls ? 2 : 1;
      if (view[1] != 0 && view[4] != kind) {
        throw SocketException(
          'dox_http_server: bind failed: the port has a server '
          '${view[4] == 2 ? 'with' : 'without'} TLS in this process',
          osError: const OSError('', 10048), // WSAEADDRINUSE
          address: ip,
          port: port,
        );
      }
      if (view[1] == 0) {
        ({int fd, int port}) made = create(ip, port, backlog);
        // FD_ACCEPT sets the shared event, never a server's own one. The
        // socket gets a handle of its own that lives as long as it does:
        // Winsock keeps the handle value and gives it to each accepted
        // socket (they inherit the event select), so a handle that a
        // closed server closed broke the accepts of the others.
        int own = c.namedEvent('${key}_accept');
        if (own == 0 || c.wsaEventSelect(made.fd, own, 8) != 0) {
          int err = c.errno();
          c.closeSocket(made.fd);
          if (own != 0) c.close(own);
          throw SocketException(
            'dox_http_server: WSAEventSelect failed',
            osError: OSError('', err),
            port: port,
          );
        }
        view[0] = made.fd;
        view[2] = made.port;
        view[3] = own;
        view[4] = kind;
      }
      view[1] = view[1] + 1;
      return SharedListener._(
        view[0],
        view[2],
        key,
        view,
        shared.handle,
        event,
      );
    } catch (_) {
      if (shared != null) c.unmap(shared.view, shared.handle);
      if (event != 0) c.close(event);
      rethrow;
    } finally {
      c.unlock(mutex);
    }
  }

  /// This server stops taking clients: the last one closes the socket.
  /// For an isolate that ends with no close, its waker does it.
  void release() {
    if (_view == nullptr) return;
    int mutex = c.lock(_lockName());
    try {
      int left = _view[1] - 1;
      _view[1] = left;
      if (left <= 0) {
        c.closeSocket(fd);
        c.close(_view[3]);
        _view[0] = 0;
        _view[2] = 0;
        _view[3] = 0;
        _view[4] = 0;
      }
    } finally {
      c.unlock(mutex);
    }
    c.unmap(_view, _mapping);
    _view = nullptr;
  }

  /// A wake that this server may have taken goes to another server, then
  /// the event handle closes (after the waker stopped).
  void giveBack({bool close = false}) {
    c.setWinEvent(event);
    if (close) c.close(event);
  }
}

/// macOS: a new fd of the listening socket that another isolate of this
/// process has on [address] (a sockaddr), or -1.
/// ponytail: looks at the first 65536 fds (some ms, only at a bind).
int dupListener(Uint8List address) {
  for (int fd = 0; fd < 65536; fd++) {
    if (!_hasAddress(fd, address)) continue;
    // the checks are on the new fd: another isolate can close [fd] at any
    // time, and its number can then be another file
    int copy = c.fcntl(fd, 67, 0); // F_DUPFD_CLOEXEC
    if (copy < 0) continue;
    OpenFds.add(copy);
    if (_hasAddress(copy, address) && _canShare(copy)) return copy;
    c.close(copy);
  }
  return -1;
}

bool _hasAddress(int fd, Uint8List address) {
  Uint8List name = Uint8List(128);
  Uint32List size = Uint32List(1)..[0] = name.length;
  if (c.getsockname(fd, name, size) < 0) return false;
  if (size[0] != address.length) return false;
  for (int i = 0; i < address.length; i++) {
    if (name[i] != address[i]) return false;
  }
  return true;
}

/// True for a socket that listens, has SO_REUSEPORT (without it, a socket
/// does not share its port) and does not block: an accept on a blocking
/// socket of other code would stop the isolate.
bool _canShare(int fd) {
  if (c.fcntl(fd, 3, 0) & 0x4 == 0) return false; // F_GETFL, O_NONBLOCK
  // TCP_CONNECTION_INFO: its first byte is the state, 1 is LISTEN (an
  // accepted client has the same address). macOS has no SO_ACCEPTCONN.
  Uint8List info = Uint8List(256);
  Uint32List size = Uint32List(1)..[0] = info.length;
  if (c.getsockopt(fd, c.ipprotoTcp, 0x106, info, size) < 0 || info[0] != 1) {
    return false;
  }
  Uint8List reuse = Uint8List(4);
  size[0] = 4;
  return c.getsockopt(fd, c.solSocket, c.soReusePort, reuse, size) == 0 &&
      reuse.any((int b) => b != 0);
}

/// macOS: runs [body] while no other isolate runs one. The lock is on the
/// executable file: all isolates can open it, and no file is left behind.
T locked<T>(T Function() body) {
  int fd = c.openFile(Platform.resolvedExecutable)?.fd ?? -1;
  if (fd >= 0) c.flock(fd, 2); // LOCK_EX
  try {
    return body();
  } finally {
    if (fd >= 0) c.close(fd); // and unlocks
  }
}
