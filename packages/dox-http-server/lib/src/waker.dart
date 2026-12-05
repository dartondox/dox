import 'dart:ffi';
import 'dart:io' show sleep;
import 'dart:isolate';

import 'package:dox_http_server/src/libc.dart' as c;
import 'package:dox_http_server/src/poller.dart';
import 'package:ffi/ffi.dart';

/// Wakes the server isolate when a socket is ready while it is idle.
///
/// An outer poller holds the server's poller fd one-shot (epoll's
/// `EPOLLONESHOT`, kqueue's `EV_ONESHOT`), and a stop event. A helper
/// isolate sleeps in a blocking (non-leaf) wait on the outer poller (one
/// helper and outer poller for all servers of an isolate, see
/// [_SharedWaker]). When
/// the server's poller has events, the helper posts one message and the
/// one-shot disarms itself, so the helper sleeps again with no message per
/// event and no message back. The server [arm]s it again (one leaf call)
/// only when a tick found
/// less than a full batch: it goes idle. If events came in between, the
/// re-arm reports them at once.
///
/// A blocked FFI call does not hold a VM mutator slot (checked: 12 helpers
/// blocked in native, 4 more isolates still ran at full speed).
///
/// Windows: with a [listen] event (a shared listener, see
/// `SharedListener`) the armed helper also waits on it while the server
/// takes clients ([accepting]), and a wake from it calls [onListen].
class Waker {
  Waker(
    this._inner,
    void Function() onWake, {
    int listen = 0,
    void Function()? onListen,
  }) {
    if (c.isWindows) {
      _onWake = onWake;
      _onListen = onListen ?? onWake;
      _port = RawReceivePort(_onWindows, 'dox_http_server');
      // the server's event is set by every socket; arm and stop are two
      // more events
      _arm = c.createEvent(nullptr, 0, 0, nullptr);
      _stopEvent = c.createEvent(nullptr, 1, 0, nullptr);
      if (listen != 0) _accepting = calloc<Int32>()..value = 1;
      Isolate.spawn(
        _waitWindows,
        _Args(
          _inner,
          _stopEvent,
          _port.sendPort,
          arm: _arm,
          listen: listen,
          accepting: _accepting.address,
        ),
        debugName: 'dox_http_server waker',
      ).ignore();
      return;
    }
    _shared = _SharedWaker.join(_inner, onWake);
  }

  final int _inner;
  int _arm = 0;
  int _stopEvent = 0;
  late final void Function() _onWake;
  late final void Function() _onListen;

  /// Windows, shared listener: 1 while the server takes clients (the
  /// helper frees it)
  Pointer<Int32> _accepting = nullptr;

  /// Windows, shared listener: the server takes new clients, or not (full,
  /// closing). A server that takes none must not take the wakes for them.
  set accepting(bool value) {
    if (_stopped || _accepting == nullptr) return;
    // the helper reads it on its next arm (the server arms when idle)
    _accepting.value = value ? 1 : 0;
  }

  void _onWindows(Object? listen) {
    if (listen == true) {
      _onListen();
    } else {
      _onWake();
    }
  }

  late final RawReceivePort _port;
  late final _SharedWaker _shared;
  bool _stopped = false;

  /// Wake the server on the next event of its poller.
  void arm() {
    if (_stopped) return;
    if (c.isWindows) {
      c.setWinEvent(_arm);
      return;
    }
    _shared.outer.oneShot(_inner);
  }

  /// Ends the helper (the last server of the isolate does). It closes the
  /// outer poller and the stop fd itself, so no fd is closed under its wait
  /// (and reused by someone else).
  void stop() {
    if (_stopped) return;
    _stopped = true;
    if (c.isWindows) {
      c.setWinEvent(_stopEvent);
      _port.close();
    } else {
      _shared.leave(_inner);
    }
  }

  static void _wait(_Args args) {
    Pointer<Uint8> buf = pollerBuffer();
    Pointer<Int64> ids = calloc<Int64>(2);
    int errors = 0;
    try {
      while (true) {
        // ponytail: back in Dart once a second, so the VM can end this
        // isolate at exit (an isolate blocked in native never checks in,
        // and the process would hang). Costs one idle thread wake a second.
        int n = Poller.waitBlocking(args.outer, buf, ids);
        if (n < 0) {
          // EINTR: a signal (the JIT profiler sends ~1000 a second). Only
          // the stop event ends the waker; other errors (a fd that is
          // gone) end it after many in a row, so it never spins.
          if (c.errno() != c.eIntr && ++errors > 1000) return;
          continue;
        }
        errors = 0;
        for (int i = 0; i < n; i++) {
          if (ids[i] == args.stop) return;
          args.port.send(ids[i]);
        }
      }
    } finally {
      calloc.free(buf);
      calloc.free(ids);
      c.close(args.outer);
      if (!c.isMac) c.close(args.stop);
    }
  }

  /// Windows: wait for an arm, then for the server's event (any socket
  /// event since its last poll), post one message, and again. With a
  /// shared listener, armed, also the accept event (while the server
  /// takes clients) and a new arm (the flag changed).
  static void _waitWindows(_Args args) {
    Pointer<IntPtr> h = calloc<IntPtr>(4);
    Pointer<Int32> accepting = Pointer<Int32>.fromAddress(args.accepting);
    try {
      int armed = 0; // 0: wait for an arm, 1: wait for the server's event
      while (true) {
        int n = 2;
        h[0] = armed == 0 ? args.arm : args.outer;
        h[1] = args.stop;
        if (armed == 1 && args.listen != 0) {
          h[n++] = args.arm;
          if (accepting.value != 0) h[n++] = args.listen;
        }
        // ponytail: 1 s timeout, so the VM can end this isolate at exit
        int r = c.waitForObjects(n, h, 0, 1000);
        if (r == 1) return; // stop
        if (r == 3 && n == 4) {
          // a new client: the auto-reset event woke only this helper
          armed = 0;
          args.port.send(true);
          continue;
        }
        if (r == 0xffffffff) {
          // WAIT_FAILED (a bad handle): no spin
          sleep(const Duration(milliseconds: 50));
          continue;
        }
        if (r != 0) continue; // timeout, or a new arm while armed
        if (armed == 0) {
          armed = 1;
        } else {
          armed = 0;
          args.port.send(null);
        }
      }
    } finally {
      calloc.free(h);
      c.close(args.arm);
      c.close(args.stop);
      c.close(args.outer); // the server's event (Poller.close leaves it)
      if (args.listen != 0) {
        c.close(args.listen);
        calloc.free(accepting);
      }
    }
  }
}

/// Linux/macOS: one helper isolate for all servers (ports) of an isolate.
/// Each helper isolate is one more mutator in the group, and with 2+ the VM
/// grows the group's new space from 2 MB to 8 MB.
class _SharedWaker {
  _SharedWaker() {
    outer.addStop();
    _port = RawReceivePort(_onMessage, 'dox_http_server');
    Isolate.spawn(
      Waker._wait,
      _Args(outer.fd, outer.stopId, _port.sendPort),
      debugName: 'dox_http_server waker',
    ).ignore();
  }

  /// the helper of this isolate (statics are per isolate), or null
  static _SharedWaker? _current;

  final Poller outer = Poller();
  late final RawReceivePort _port;

  /// the servers' poller fds and their wake calls
  final Map<int, void Function()> _wakes = <int, void Function()>{};

  static _SharedWaker join(int inner, void Function() onWake) {
    _SharedWaker shared = _current ??= _SharedWaker();
    shared._wakes[inner] = onWake;
    shared.outer.oneShot(inner, add: true);
    return shared;
  }

  /// The last server out ends the helper. The server closes its poller fd
  /// next, which drops it from [outer].
  void leave(int inner) {
    _wakes.remove(inner);
    if (_wakes.isNotEmpty) return;
    outer.stop();
    _port.close();
    _current = null;
  }

  void _onMessage(Object? inner) {
    // a late message for a closed server finds nothing (or a server that
    // got the same fd: one extra poll, harmless)
    _wakes[inner]?.call();
  }
}

class _Args {
  _Args(
    this.outer,
    this.stop,
    this.port, {
    this.arm = 0,
    this.listen = 0,
    this.accepting = 0,
  });
  final int outer;
  final int stop;
  final SendPort port;

  /// Windows: the arm event
  final int arm;

  /// Windows, shared listener: the accept event (the helper's own handle)
  /// and the address of the accepting flag; else 0
  final int listen;
  final int accepting;
}
