import 'dart:ffi';
import 'dart:isolate';

import 'package:dox_http_server/src/libc.dart' as c;
import 'package:dox_http_server/src/poller.dart';
import 'package:ffi/ffi.dart';

/// Wakes the server isolate when a socket is ready while it is idle.
///
/// An outer poller holds the server's poller fd one-shot (epoll's
/// `EPOLLONESHOT`, kqueue's `EV_ONESHOT`), and a stop event. A helper
/// isolate sleeps in a blocking (non-leaf) wait on the outer poller. When
/// the server's poller has events, the helper posts one message and the
/// one-shot disarms itself, so the helper sleeps again with no message per
/// event and no message back. The server [arm]s it again (one leaf call)
/// only when a tick found
/// less than a full batch: it goes idle. If events came in between, the
/// re-arm reports them at once.
///
/// A blocked FFI call does not hold a VM mutator slot (checked: 12 helpers
/// blocked in native, 4 more isolates still ran at full speed).
class Waker {
  Waker(this._inner, void Function() onWake) {
    _outer.oneShot(_inner, add: true);
    _outer.addStop();
    _port = RawReceivePort((Object? _) => onWake(), 'dox_http_server');
    Isolate.spawn(
      _wait,
      _Args(_outer.fd, _outer.stopId, _port.sendPort),
      debugName: 'dox_http_server waker',
    ).ignore();
  }

  final int _inner;
  final Poller _outer = Poller();
  late final RawReceivePort _port;
  bool _stopped = false;

  /// Wake the server on the next event of its poller.
  void arm() {
    if (_stopped) return;
    _outer.oneShot(_inner);
  }

  /// Ends the helper. It closes the outer poller and the stop fd itself,
  /// so no fd is closed under its wait (and reused by someone else).
  void stop() {
    if (_stopped) return;
    _stopped = true;
    _outer.stop();
    _port.close();
  }

  static void _wait(_Args args) {
    Pointer<Uint8> buf = pollerBuffer();
    Pointer<Int64> ids = calloc<Int64>(2);
    try {
      while (true) {
        // ponytail: back in Dart once a second, so the VM can end this
        // isolate at exit (an isolate blocked in native never checks in,
        // and the process would hang). Costs one idle thread wake a second.
        int n = Poller.waitBlocking(args.outer, buf, ids);
        if (n < 0) {
          if (c.errno() == c.eIntr) continue;
          return;
        }
        bool wake = false;
        for (int i = 0; i < n; i++) {
          if (ids[i] == args.stop) return;
          wake = true;
        }
        if (wake) args.port.send(null);
      }
    } finally {
      calloc.free(buf);
      calloc.free(ids);
      c.close(args.outer);
      if (!c.isMac) c.close(args.stop);
    }
  }
}

class _Args {
  _Args(this.outer, this.stop, this.port);
  final int outer;
  final int stop;
  final SendPort port;
}
