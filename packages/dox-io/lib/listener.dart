/// One listening socket for several isolates of the process.
///
/// Only for the Dox packages: the API can change in each version.
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/src/address.dart';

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
  /// (see [open]) (64-bit each)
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
  /// process, made by [create] when no server has it. A server joins only one
  /// of its own [kind] (1 HTTP, 2 HTTPS, 3 a plain socket): else a bind error,
  /// like a port that another process holds.
  static SharedListener open(
    InternetAddress? ip,
    int port,
    int backlog,
    int kind,
    ({int fd, int port}) Function(InternetAddress?, int, int) create,
  ) {
    // every isolate, also one that only joins (see c.startup)
    c.startup();
    // with no port, the OS picks one: it is a new socket always
    bool unix = ip?.type == InternetAddressType.unix;
    ({int fd, int port})? made;
    if (port == 0 && !unix) {
      made = create(ip, port, backlog);
      port = made.port;
    }
    // the session namespace: the pid keeps other processes out
    String host = unix ? _nameOf(ip!.address) : ip?.address ?? '*';
    String key = 'Local\\DOX_LISTEN_${pid}_${host}_$port';
    int mutex = c.lock(_lockName());
    ({Pointer<Int64> view, int handle})? shared;
    int event = 0;
    try {
      shared = c.sharedMemory('${key}_map', 40);
      if (shared == null) {
        throw SocketException('dox_io: no shared memory for $key');
      }
      Pointer<Int64> view = shared.view;
      event = c.namedEvent('${key}_accept');
      if (event == 0) {
        throw SocketException('dox_io: no accept event for $key');
      }
      if (view[1] != 0 && view[4] != kind) {
        throw SocketException(
          'dox_io: bind failed: the port has a server of another kind in this '
          'process (HTTP, HTTPS or a plain socket)',
          osError: const OSError('', 10048), // WSAEADDRINUSE
          address: ip,
          port: port,
        );
      }
      if (view[1] == 0) {
        made ??= create(ip, port, backlog);
        // FD_ACCEPT sets the shared event, never a server's own one. The
        // socket gets a handle of its own that lives as long as it does:
        // Winsock keeps the handle value and gives it to each accepted
        // socket (they inherit the event select), so a handle that a
        // closed server closed broke the accepts of the others.
        int own = c.namedEvent('${key}_accept');
        int err = 0;
        bool selected = false;
        // each failed call two times, see [c.callError]
        if (own == 0) {
          c.callError();
          own = c.namedEvent('${key}_accept');
          if (own == 0) err = c.callError();
        }
        for (int i = 0; own != 0 && !selected && i < 2; i++) {
          selected = c.wsaEventSelect(made.fd, own, 8) == 0;
          if (!selected) err = c.callError();
        }
        if (!selected) {
          if (own != 0) c.close(own);
          throw SocketException(
            'dox_io: WSAEventSelect failed',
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
      if (made != null) c.closeSocket(made.fd);
      if (shared != null) c.unmap(shared.view, shared.handle);
      if (event != 0) c.close(event);
      rethrow;
    } finally {
      c.unlock(mutex);
    }
  }

  /// The path of a Unix socket for the name of a mapping, which can have no
  /// `\`. The folder can have more than one spelling, and Windows ignores the
  /// case.
  static String _nameOf(String path) {
    File file = File(path);
    String folder;
    try {
      folder = file.parent.resolveSymbolicLinksSync();
    } on FileSystemException {
      // no such folder: the bind says it
      folder = file.parent.absolute.path;
    }
    return '$folder/${file.uri.pathSegments.last}'
        .replaceAll('\\', '/')
        .toLowerCase();
  }

  /// This server stops taking clients: the last one closes the socket (true).
  /// For an isolate that ends with no close, its waker does it.
  bool release() {
    if (_view == nullptr) return false;
    int mutex = c.lock(_lockName());
    int left;
    try {
      left = _view[1] - 1;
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
    return left <= 0;
  }

  /// A wake that this server may have taken goes to another server, then
  /// the event handle closes (after the waker stopped).
  void giveBack({bool close = false}) {
    c.setWinEvent(event);
    if (close) c.close(event);
  }
}

/// Linux and macOS: makes the socket [onto] a second fd of the listening socket
/// that another isolate of this process has on [address] (a sockaddr) and
/// shares. False when there is none: then [onto] is of no more use.
/// ponytail: looks at the first 65536 fds (some ms, only at a bind).
bool dupListener(Uint8List address, int onto, int mark) {
  for (int fd = 0; fd < 65536; fd++) {
    if (fd == onto || !_hasAddress(fd, address)) continue;
    // the checks are on the new fd: another isolate can close [fd] at any
    // time, and its number can then be another file
    if (c.duplicateOnto(fd, onto) &&
        _hasAddress(onto, address) &&
        _canShare(onto, mark)) {
      return true;
    }
  }
  return false;
}

/// Linux and macOS: true when a socket of this process listens on [address]
/// (a sockaddr).
bool hasListener(Uint8List address) {
  for (int fd = 0; fd < 65536; fd++) {
    if (_hasAddress(fd, address) && _listens(fd)) return true;
  }
  return false;
}

final Uint8List _name = Uint8List(128);
final Uint32List _size = Uint32List(1);

bool _hasAddress(int fd, Uint8List address) {
  _size[0] = _name.length;
  if (c.trySockname(fd, _name, _size) < 0) return false;
  int same = 0;
  while (same < _size[0] &&
      same < address.length &&
      _name[same] == address[same]) {
    same++;
  }
  if (same == address.length && same == _size[0]) return true;
  return c.familyOf(address) == c.afUnix &&
      c.familyOf(_name) == c.afUnix &&
      _samePath(Uint8List.sublistView(_name, 0, _size[0]), address);
}

/// The path of a Unix socket can have more than one spelling.
bool _samePath(Uint8List a, Uint8List b) {
  String path = SocketAddress.decode(a).address;
  String other = SocketAddress.decode(b).address;
  try {
    // no path: a client, or a name of Linux that is no file
    return path != '' &&
        other != '' &&
        FileSystemEntity.identicalSync(path, other);
  } on FileSystemException {
    // one of the files is gone
    return false;
  }
}

/// The mark of a plain socket that shares its address: SO_BROADCAST, which does
/// nothing on a socket that listens. The mark of an HTTP server is
/// SO_REUSEPORT. So none of the two takes the socket of the other.
final int plainMark = c.isMac ? 0x20 : 6;

/// True for a socket that listens, has the [mark] (without it, a socket
/// does not share its port) and does not block: an accept on a blocking
/// socket of other code would stop the isolate.
bool _canShare(int fd, int mark) {
  // F_GETFL, O_NONBLOCK
  if (c.fcntl(fd, 3, 0) & (c.isMac ? 0x4 : 0x800) == 0) return false;
  if (!_listens(fd)) return false;
  Uint8List reuse = Uint8List(4);
  Uint32List size = Uint32List(1)..[0] = 4;
  return c.getsockopt(fd, c.solSocket, mark, reuse, size) == 0 &&
      reuse.any((int b) => b != 0);
}

/// An accepted client has the address of its listening socket, so the address
/// is not enough.
bool _listens(int fd) {
  Uint8List info = Uint8List(256);
  Uint32List size = Uint32List(1)..[0] = info.length;
  if (!c.isMac) {
    // SO_ACCEPTCONN
    return c.getsockopt(fd, c.solSocket, 30, info, size) == 0 && info[0] == 1;
  }
  // macOS has no SO_ACCEPTCONN. TCP_CONNECTION_INFO: its first byte is the
  // state, 1 is LISTEN.
  if (c.getsockopt(fd, c.ipprotoTcp, 0x106, info, size) == 0) {
    return info[0] == 1;
  }
  // a Unix socket: ENOTCONN (a client that left gives EINVAL)
  return c.peerName(fd) == null && c.errno() == 57;
}

/// Linux and macOS: runs [body] while no other isolate runs one. The lock is
/// on the executable file: all isolates can open it, and no file is left
/// behind.
T locked<T>(T Function() body) {
  int fd = c.openFile(Platform.resolvedExecutable)?.fd ?? -1;
  if (fd >= 0) c.flock(fd, 2); // LOCK_EX
  try {
    return body();
  } finally {
    if (fd >= 0) {
      // LOCK_UN: a kill can come before the close, and a process that just
      // forked can have a copy of the fd
      c.flock(fd, 8);
      c.close(fd);
    }
  }
}
