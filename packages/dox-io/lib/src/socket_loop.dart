import 'dart:async';
import 'dart:isolate';

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/listener.dart';
import 'package:dox_io/poller.dart';
import 'package:dox_io/src/native_socket.dart';
import 'package:dox_io/waker.dart';

/// Gives the events of the OS to the sockets of this isolate.
///
/// Each isolate that uses a socket has one, and no isolate shares it. It has
/// its own [Poller], so a socket never needs another thread. The [Waker]
/// sleeps for it while no socket is ready. While sockets are ready, the loop
/// polls once in each turn of the event loop, and does not use the waker.
///
/// The isolate stays alive while a socket is in here.
final class SocketLoop {
  /// [listener]: only on Windows, for the socket that several isolates share.
  /// It has a loop of its own, because the shared event needs its own waker.
  SocketLoop({this._listener}) {
    if (!c.isSupported) {
      throw UnsupportedError(
        'The sockets of dox_io run on Linux, macOS and Windows.',
      );
    }
    SharedListener? listener = _listener;
    _waker = Waker(
      _poller,
      _wake,
      shared: listener == null
          ? null
          : (
              event: listener.wakerEvent(),
              onEvent: _wake,
              onIsolateEnd: listener.cleanUp,
            ),
    );
  }

  /// the loop of this isolate
  static final SocketLoop current = SocketLoop();

  final SharedListener? _listener;
  final Poller _poller = Poller();
  late final Waker _waker;
  final Map<int, NativeSocket> _sockets = <int, NativeSocket>{};

  /// Windows: the sockets whose connect goes on. Before Windows 10 version
  /// 2004, WSAPoll does not tell that a connect failed.
  final Set<NativeSocket> _connecting = <NativeSocket>{};

  /// closed sockets that did not get [NativeSocket.onDestroyed] yet
  List<NativeSocket> _closed = <NativeSocket>[];

  /// Gives [_run] its next turn. Not a timer: each zero timer also wakes the
  /// event handler thread of the VM.
  late final RawReceivePort _port = RawReceivePort(_runScheduled, 'dox_io turn')
    ..keepIsolateAlive = false;
  late final SendPort _nextTurn = _port.sendPort;
  bool _scheduled = false;

  /// the count of the polls
  int get turns => _turn;
  int _turn = 0;

  /// Puts [socket] in the loop: the events (epoll bits) come to
  /// [NativeSocket.onEvents] until [leave].
  void join(NativeSocket socket, int events) {
    _sockets[socket.fd] = socket;
    if (c.isWindows && socket.isConnecting) _connecting.add(socket);
    if (_sockets.length == 1) _waker.busy(true);
    socket.pollUse = _poller.newUse();
    _poller.set(
      socket.fd,
      events,
      add: true,
      select: _listener == null,
      use: socket.pollUse,
    );
    // it is often ready now: that needs no waker
    _schedule();
  }

  /// [socket] wants other events. [add] after [ignore].
  void change(NativeSocket socket, int events, {bool add = false}) {
    if (add) socket.pollUse = _poller.newUse();
    _poller.set(
      socket.fd,
      events,
      add: add,
      select: _listener == null,
      use: socket.pollUse,
    );
    // Windows gives no new event for bytes that came before
    if (c.isWindows) _schedule();
    if (_listener != null) {
      // one that takes no clients now must not keep the wake from the others
      _waker.takesShared = events != 0;
      if (events == 0) _listener.giveBack();
    }
  }

  /// No events of [socket] any more, but it still keeps the isolate alive.
  void ignore(NativeSocket socket) => _poller.ignore(socket.fd);

  /// [socket] closes. Call it before the close. [shared]: the socket also has
  /// another fd, so the OS does not forget this one at the close.
  void leave(NativeSocket socket, {bool shared = false}) {
    if (_sockets.remove(socket.fd) == null) return;
    if (shared) {
      _poller.ignore(socket.fd);
    } else {
      _poller.remove(socket.fd);
    }
    if (_sockets.isEmpty) _waker.busy(false);
    if (_listener != null) {
      _waker
        ..leftShared()
        ..stop();
      _poller.close();
    }
  }

  /// [socket] gets [NativeSocket.onDestroyed] in the next turn.
  void destroyLater(NativeSocket socket) {
    _closed.add(socket);
    _port.keepIsolateAlive = true;
    _schedule();
  }

  /// After the poll: that one took the event back which woke this loop, so a
  /// connect that fails later wakes it again.
  void _checkConnects() {
    for (NativeSocket socket in _connecting.toList()) {
      if (socket.isConnecting && !socket.isClosing) {
        int error = c.socketError(socket.fd);
        if (error == 0) continue;
        socket.failed(error);
      }
      _connecting.remove(socket);
    }
  }

  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    _nextTurn.send(null);
  }

  void _runScheduled(Object? _) {
    _scheduled = false;
    _run();
  }

  void _wake() {
    if (!_scheduled) _run();
  }

  void _run() {
    _turn++;
    if (_closed.isNotEmpty) {
      List<NativeSocket> closed = _closed;
      _closed = <NativeSocket>[];
      _port.keepIsolateAlive = false;
      for (NativeSocket socket in closed) {
        socket.onDestroyed();
      }
    }
    // the loop of a shared listener ends with its socket
    if (_listener != null && _sockets.isEmpty) {
      if (_closed.isEmpty) _port.close();
      return;
    }
    int n = _poller.waitNow();
    int idle = 0;
    for (int i = 0; i < n; i++) {
      NativeSocket? socket = _sockets[_poller.fdAt(i)];
      // another use: the event of a closed socket with the same fd
      if (socket != null && socket.pollUse != _poller.useAt(i)) socket = null;
      int events = _poller.eventsAt(i);
      if (c.isWindows &&
          events == c.epollHup &&
          (socket?.isClosedRead ?? false)) {
        // WSAPoll gives the end of the other side always. A socket that waits
        // for room to write must not turn the loop.
        idle++;
        continue;
      }
      if (socket == null) continue;
      try {
        socket.onEvents(events);
      } on Object catch (error, stack) {
        // a throw in the code of one socket does not stop the others
        Zone.root.handleUncaughtError(error, stack);
      }
    }
    if (_connecting.isNotEmpty) _checkConnects();
    if (n > idle || _closed.isNotEmpty) {
      _schedule();
    } else {
      _waker.arm();
    }
  }
}
