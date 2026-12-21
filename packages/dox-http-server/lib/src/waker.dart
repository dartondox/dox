import 'dart:async';
import 'dart:ffi';
import 'dart:io' show sleep;
import 'dart:isolate';

import 'package:dox_http_server/src/libc.dart' as c;
import 'package:dox_http_server/src/listener.dart';
import 'package:dox_http_server/src/open_fds.dart';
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
/// The helper outlives the server isolate. When that one dies (an uncaught
/// error, a kill), the helper sees it within a second and closes its
/// sockets ([OpenFds]). The OS would keep them open until the process ends,
/// and Linux would give new clients to the listening socket of the dead one.
///
/// Windows: with a [SharedListener] the armed helper also waits on it while
/// the server takes clients ([accepting]), and a wake from it calls
/// [onListen].
class Waker {
  Waker(
    this._inner,
    void Function() onWake, {
    SharedListener? listener,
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
      if (listener != null) _accepting = calloc<Int32>(2)..value = 1;
      // one table for all servers of the isolate, but a helper for each
      // server: only one gets it. ponytail: when that server closes first,
      // the sockets of the others stay open after a crash.
      _hasTable = !_tableTaken;
      _tableTaken = true;
      _spawnWaker(
        _waitWindows,
        _Args(
          _inner,
          _stopEvent,
          _port.sendPort,
          arm: _arm,
          listen: listener?.wakerEvent() ?? 0,
          accepting: _accepting.address,
          listener: listener?.parts,
          fds: _hasTable ? OpenFds.address : 0,
        ),
        _ready,
      );
      return;
    }
    _shared = _SharedWaker.join(_inner, onWake);
  }

  final int _inner;
  int _arm = 0;
  int _stopEvent = 0;

  /// Windows: a helper of this isolate has the table of [OpenFds]
  static bool _tableTaken = false;
  bool _hasTable = false;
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

  /// Windows: the server left its shared listener
  void released() {
    if (!_stopped && _accepting != nullptr) _accepting[1] = 1;
  }

  /// Linux and macOS: done when the helper of this isolate runs and watches
  /// it. A bind opens its socket only then: the helper closes it when the
  /// isolate dies. Call [release] after the bind.
  static Future<void> hold() =>
      c.isWindows ? Future<void>.value() : _SharedWaker.hold();

  static void release() {
    if (!c.isWindows) _SharedWaker.release();
  }

  /// Windows: done when the helper watches this isolate. ponytail: an
  /// isolate that dies in the millisecond before it leaves its socket open.
  Future<void> get ready => c.isWindows ? _ready.future : Future<void>.value();
  final Completer<void> _ready = Completer<void>();

  static void _spawnWaker(
    void Function(_Args) entry,
    _Args args,
    Completer<void> ready,
  ) {
    Isolate.spawn(entry, args, debugName: 'dox_http_server waker').then(
      (Isolate _) {},
      onError: (Object error, StackTrace stack) {
        // no helper, no wakes: the bind fails
        if (!ready.isCompleted) ready.completeError(error, stack);
      },
    );
  }

  void _onWindows(Object? listen) {
    if (listen == _watching) {
      if (!_ready.isCompleted) _ready.complete();
    } else if (listen == true) {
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
      if (_hasTable) _tableTaken = false;
      _port.close();
      if (!_ready.isCompleted) _ready.complete();
    } else {
      _shared.leave(_inner);
    }
  }

  static Future<void> _wait(_Args args) async {
    Pointer<Uint8> buf = pollerBuffer();
    int errors = 0;
    _Owner owner = _Owner(args);
    try {
      while (true) {
        // ponytail: back in Dart once a second, so the VM can end this
        // isolate at exit (an isolate blocked in native never checks in,
        // and the process would hang). Costs one idle thread wake a second.
        bool dead = owner.dead;
        int n = Poller.waitBlocking(args.outer, buf, now: dead);
        if (n == 0) {
          // no wake came: see if the server isolate ended (then none
          // comes). One more poll after that: a stop that it sent before
          // means that another helper has the table.
          if (dead) break;
          await owner.look();
        }
        if (n < 0) {
          // EINTR: a signal (the JIT profiler sends ~1000 a second). Only
          // the stop event ends the waker; other errors (a fd that is
          // gone) end it after many in a row, so it never spins.
          if (c.errno() != c.eIntr && ++errors > 1000) return;
          continue;
        }
        errors = 0;
        for (int i = 0; i < n; i++) {
          int id = Poller.waitedId(buf, i);
          if (id == args.stop) return;
          args.port.send(id);
        }
      }
      OpenFds.closeAll(args.fds);
    } finally {
      owner.close();
      calloc.free(buf);
      c.close(args.outer);
      if (!c.isMac) c.close(args.stop);
    }
  }

  /// Windows: wait for an arm, then for the server's event (any socket
  /// event since its last poll), post one message, and again. With a
  /// shared listener, armed, also the accept event (while the server
  /// takes clients) and a new arm (the flag changed).
  static Future<void> _waitWindows(_Args args) async {
    Pointer<IntPtr> h = calloc<IntPtr>(4);
    Pointer<Int32> accepting = Pointer<Int32>.fromAddress(args.accepting);
    _Owner owner = _Owner(args);
    try {
      int armed = 0; // 0: wait for an arm, 1: wait for the server's event
      while (true) {
        bool dead = owner.dead;
        int n = 2;
        h[0] = armed == 0 ? args.arm : args.outer;
        h[1] = args.stop;
        if (armed == 1 && args.listen != 0) {
          h[n++] = args.arm;
          if (accepting.value != 0) h[n++] = args.listen;
        }
        // ponytail: 1 s timeout, so the VM can end this isolate at exit
        int r = c.waitForObjects(n, h, 0, dead ? 0 : 1000);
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
        if (r == _waitTimeout) {
          if (dead) break; // see _wait
          await owner.look();
        }
        if (r != 0) continue; // timeout, or a new arm while armed
        if (armed == 0) {
          armed = 1;
        } else {
          armed = 0;
          args.port.send(null);
        }
      }
      // the shared listener is not in the table: other servers use it
      if (args.listener != null && accepting[1] == 0) {
        SharedListener.ofParts(args.listener!)
          ..release()
          ..giveBack(close: true);
      }
      if (args.fds != 0) OpenFds.closeAll(args.fds);
    } finally {
      owner.close();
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
    try {
      outer.addStop();
    } on Object {
      outer.close();
      rethrow;
    }
    _port = RawReceivePort(_onMessage, 'dox_http_server');
    Waker._spawnWaker(
      Waker._wait,
      _Args(outer.fd, outer.stopId, _port.sendPort),
      ready,
    );
  }

  /// the helper of this isolate (statics are per isolate), or null
  static _SharedWaker? _current;

  final Poller outer = Poller();

  /// see [Waker.ready]
  final Completer<void> ready = Completer<void>();
  late final RawReceivePort _port;

  /// the servers' poller fds and their wake calls
  final Map<int, void Function()> _wakes = <int, void Function()>{};

  /// the binds that wait for [ready], or open their socket now
  int _binds = 0;

  /// ponytail: a helper whose isolate dies before it watches never ends (an
  /// idle isolate and 2 descriptors, no port).
  static Future<void> hold() async {
    _SharedWaker shared = _current ??= _SharedWaker();
    shared._binds++;
    try {
      await shared.ready.future;
    } on Object {
      shared._binds--;
      if (identical(_current, shared)) _current = null;
      shared._port.close();
      rethrow;
    }
  }

  static void release() {
    _SharedWaker shared = _current!;
    shared._binds--;
    shared._endUnused();
  }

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
    _endUnused();
  }

  void _endUnused() {
    if (_wakes.isNotEmpty || _binds > 0) return;
    outer.stop();
    _port.close();
    _current = null;
  }

  void _onMessage(Object? inner) {
    if (inner == _watching) {
      if (!ready.isCompleted) ready.complete();
      return;
    }
    // a late message for a closed server finds nothing (or a server that
    // got the same fd: one extra poll, harmless)
    _wakes[inner]?.call();
  }
}

/// what a helper sends first: it watches the server isolate
const String _watching = 'watching';

/// WAIT_TIMEOUT
const int _waitTimeout = 0x102;

/// For the helper: tells when the server isolate ended.
class _Owner {
  _Owner(_Args args) {
    Isolate(args.owner).addOnExitListener(_exit.sendPort);
    args.port.send(_watching);
  }

  late final RawReceivePort _exit = RawReceivePort(_onExit);
  bool dead = false;

  void _onExit(Object? _) => dead = true;

  /// One turn of the event loop: the exit message comes in.
  Future<void> look() => Future<void>.delayed(Duration.zero);

  void close() => _exit.close();
}

class _Args {
  _Args(
    this.outer,
    this.stop,
    this.port, {
    this.arm = 0,
    this.listen = 0,
    this.accepting = 0,
    this.listener,
    int? fds,
  }) : fds = fds ?? OpenFds.address;
  final int outer;
  final int stop;
  final SendPort port;

  /// the server isolate
  final SendPort owner = Isolate.current.controlPort;

  /// the table of its sockets (see [OpenFds]), 0 for none
  final int fds;

  /// Windows: its shared listener
  final ListenerParts? listener;

  /// Windows: the arm event
  final int arm;

  /// Windows, shared listener: the accept event (the helper's own handle)
  /// and the address of the accepting flag; else 0
  final int listen;
  final int accepting;
}
