import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dox_http_server/src/libc.dart' as c;
import 'package:ffi/ffi.dart';

/// Wakes the server isolate when a socket is ready while it is idle.
///
/// An outer epoll holds the server's epoll fd with `EPOLLONESHOT`, and an
/// eventfd to stop. A helper isolate sleeps in a blocking (non-leaf)
/// epoll_wait on the outer epoll. When the server's epoll has events, the
/// helper posts one message and the one-shot disarms itself, so the helper
/// sleeps again with no message per event and no message back. The server
/// [arm]s it again (one epoll_ctl, a leaf call) only when a tick found
/// less than a full batch: it goes idle. If events came in between, the
/// re-arm reports them at once.
///
/// A blocked FFI call does not hold a VM mutator slot (checked: 12 helpers
/// blocked in native, 4 more isolates still ran at full speed).
class Waker {
  Waker(this._inner, void Function() onWake)
    : _outer = c.epollCreate1(c.sockCloExec),
      _stop = c.eventfd(0, c.sockNonBlock | c.sockCloExec) {
    if (_outer < 0 || _stop < 0) {
      throw StateError('dox_http_server: no waker (errno ${c.errno()})');
    }
    _port = RawReceivePort((Object? _) => onWake(), 'dox_http_server');
    c.setEvent(_event, c.epollIn | c.epollOneShot, _inner);
    c.epollCtl(_outer, c.epollCtlAdd, _inner, _event.address);
    c.setEvent(_event, c.epollIn, _stop);
    c.epollCtl(_outer, c.epollCtlAdd, _stop, _event.address);
    Isolate.spawn(
      _wait,
      _Args(_outer, _stop, _port.sendPort),
      debugName: 'dox_http_server waker',
    ).ignore();
  }

  final int _inner;
  final int _outer;
  final int _stop;
  late final RawReceivePort _port;
  final Uint8List _event = Uint8List(16);
  bool _stopped = false;

  /// Wake the server on the next event of its epoll.
  void arm() {
    if (_stopped) return;
    c.setEvent(_event, c.epollIn | c.epollOneShot, _inner);
    c.epollCtl(_outer, c.epollCtlMod, _inner, _event.address);
  }

  /// Ends the helper. It closes the outer epoll and the eventfd itself,
  /// so no fd is closed under its wait (and reused by someone else).
  void stop() {
    if (_stopped) return;
    _stopped = true;
    Uint8List one = Uint8List(8)..[0] = 1;
    c.write(_stop, one.address, 8);
    _port.close();
  }

  static void _wait(_Args args) {
    Pointer<Uint8> events = calloc<Uint8>(2 * 16);
    try {
      while (true) {
        // ponytail: back in Dart once a second, so the VM can end this
        // isolate at exit (an isolate blocked in native never checks in,
        // and the process would hang). Costs one idle thread wake a second.
        int n = c.epollWaitBlocking(args.outer, events, 2, 1000);
        if (n < 0) {
          if (c.errno() == c.eIntr) continue;
          return;
        }
        bool wake = false;
        for (int i = 0; i < n; i++) {
          int fd = (events + i * c.eventSize + c.eventDataAt)
              .cast<Int32>()
              .value;
          if (fd == args.stop) return;
          wake = true;
        }
        if (wake) args.port.send(null);
      }
    } finally {
      calloc.free(events);
      c.close(args.outer);
      c.close(args.stop);
    }
  }
}

class _Args {
  _Args(this.outer, this.stop, this.port);
  final int outer;
  final int stop;
  final SendPort port;
}
