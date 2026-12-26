/// Wakes an idle isolate when a socket of its poller is ready.
///
/// Only for the Dox packages: the API can change in each version.
library;

import 'dart:async';
import 'dart:developer';
import 'dart:ffi';
import 'dart:io' show sleep;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/open_fds.dart';
import 'package:dox_io/poller.dart';
import 'package:ffi/ffi.dart';

/// Windows: an event that this poller shares with pollers of other isolates
/// (for a socket that all of them have). The [Waker] also waits for it.
typedef SharedEvent = ({
  /// a handle of its own: the helper closes it
  int event,

  /// the event came: only this waker got it
  void Function() onEvent,

  /// Runs in the helper when the isolate ended and [Waker.leftShared] was
  /// not called. It must be a function that an isolate can send to another.
  void Function() onIsolateEnd,
});

/// Wakes an idle isolate when a socket of [Poller] is ready, or when a time
/// comes.
///
/// A helper isolate sleeps in a blocking (non-leaf) call. On Linux and macOS
/// it waits on an outer poller that has the poller of each waker as a
/// one-shot (epoll's `EPOLLONESHOT`, kqueue's `EV_ONESHOT`). When a poller
/// has events, the helper posts one message and the one-shot is off, so the
/// helper sleeps again with no message per event and no message back. The
/// isolate calls [arm] (one leaf call) only when it goes idle. If events came
/// in between, that reports them at once.
///
/// One helper serves all wakers of an isolate: each helper isolate is one
/// more mutator in the group, and with 2 or more the VM grows the new space
/// of the group from 2 MB to 8 MB. On Windows each waker has its own helper,
/// which waits on the event that all sockets of the poller set.
///
/// A blocked FFI call does not hold a VM mutator slot (checked: 12 helpers
/// blocked in native, 4 more isolates still ran at full speed).
///
/// The helper outlives the isolate. When that one ends (also after an
/// uncaught error or a kill), a finalizer tells the helper, and it closes the
/// sockets in the table of [OpenFds].
final class Waker {
  /// The waker does not keep the isolate alive: see [busy]. [onWake] and
  /// [onDue] keep what they use, so give them a `WeakReference` when the
  /// owner of the poller may be collected.
  Waker(this._poller, this._onWake, {this._onDue, SharedEvent? shared})
    : _onShared = shared?.onEvent {
    _helper = c.isWindows
        ? _Helper(event: _poller.fd, shared: shared)
        : _Helper._current ??= _Helper();
    _helper.join(this);
  }

  final Poller _poller;
  final void Function() _onWake;
  final void Function()? _onDue;
  final void Function()? _onShared;
  late final _Helper _helper;
  bool _busy = false;
  bool _stopped = false;

  /// Linux and macOS: done when the helper of this isolate runs. Open a
  /// socket that others must not find after a crash (one that listens) only
  /// then. Call [release] after the [Waker] is there.
  static Future<void> hold() =>
      c.isWindows ? Future<void>.value() : _Helper.hold();

  static void release() {
    if (!c.isWindows) _Helper._current!.release();
  }

  /// Linux and macOS, for [OpenFds]: starts the helper when there is none.
  static void guard() {
    if (_Helper._current == null) (_Helper._current = _Helper())._endUnused();
  }

  /// Windows: done when the helper runs. ponytail: an isolate that dies in
  /// the millisecond before it leaves its sockets open.
  Future<void> get ready =>
      c.isWindows ? _helper.ready.future : Future<void>.value();

  /// While it is on, the isolate does not end.
  void busy(bool on) {
    if (on == _busy || _stopped) return;
    _busy = on;
    _helper.keepAlive(on);
  }

  /// Wake the isolate on the next event of the poller.
  void arm() {
    if (_stopped) return;
    if (c.isWindows) {
      _helper.armWindows();
    } else {
      _helper._outer.oneShot(_poller.fd);
    }
  }

  /// Call `onDue` of each waker of this isolate at [at] (microseconds of
  /// [Timeline.now]) or before. The time is forgotten then: give the next one.
  /// A Dart timer can not do that: it keeps the isolate alive.
  void due(int at) {
    if (!_stopped) _helper.due(at);
  }

  /// Windows: this waker takes the shared event, or not. One that can not
  /// use it must not take it from the others.
  set takesShared(bool value) {
    // the helper reads it on its next arm
    if (!_stopped) _helper._words[_takes] = value ? 1 : 0;
  }

  /// Windows: the owner of this waker does not use the shared socket any
  /// more.
  void leftShared() {
    if (!_stopped) _helper._words[_left] = 1;
  }

  /// No wakes any more. Close the poller next.
  void stop() {
    if (_stopped) return;
    busy(false);
    _stopped = true;
    _helper.leave(this);
  }
}

// The words that the isolate shares with its helper, which frees them.

/// the due time, in microseconds of [Timeline.now]
const int _dueAt = 0;

/// Windows: not 0 when the helper must watch the event of the poller
const int _armed = 1;

/// Windows, shared event: see [Waker.takesShared] and [Waker.leftShared]
const int _takes = 2;
const int _left = 3;

/// not 0 for a stop with the isolate alive
const int _ended = 4;

/// Windows: not 0 for the helper that closes the table of [OpenFds]
const int _table = 5;

/// The due time that the helper reported. The isolate clears it with each new
/// due time, so the same time again is reported again.
const int _told = 6;

/// Linux and macOS: 1 when the helper can start, -1 when it must end because
/// the process has no file left
const int _go = 7;

/// Linux and macOS: two fds of 32 bits, the socket that the helper reads and the
/// one that kicks and stops it, and then the outer poller. -1 for none.
const int _pair = 8;
const int _outerFd = 9;

/// Linux and macOS: 0 while [_pair] has no files, whatever is in it. 1 when it
/// has them. 2 when the socket that stops the helper has its mark: only then a
/// finalizer can close it.
const int _made = 10;

const int _wordCount = 11;

const int _never = 0x7fffffffffffffff;

/// The side of a helper that its isolate has.
class _Helper implements Finalizable {
  _Helper({int event = 0, SharedEvent? shared}) {
    _words[_dueAt] = _never;
    _words[_takes] = 1;
    List<int> files = const <int>[];
    if (c.isWindows) {
      _kick = c.createEvent(nullptr, 0, 0, nullptr);
      _stop = c.createEvent(nullptr, 1, 0, nullptr);
      _stopper.attach(this, c.token(_stop), detach: this);
      files = <int>[_stop, _kick, event];
      if (_all.isEmpty) _words[_table] = 1;
      _all.add(this);
    } else {
      _words[_pair] = _words[_outerFd] = -1;
      // the order is important, see [_markEnd]
      c.nativeCloser;
      _markEnd;
    }
    _port = RawReceivePort(_onMessage, 'dox_io')..keepIsolateAlive = false;
    Isolate.spawn(
      c.isWindows ? _waitWindows : _wait,
      _Args(
        files,
        _words.address,
        _port.sendPort,
        OpenFds.address,
        shared?.event ?? 0,
        shared?.onIsolateEnd,
      ),
      debugName: 'dox_io waker',
    ).then(
      (Isolate _) {},
      onError: (Object error, StackTrace stack) {
        // no helper, no wakes
        if (identical(_current, this)) {
          _current = null;
          OpenFds.unguard();
        }
        _port.close();
        if (!ready.isCompleted) ready.completeError(error, stack);
      },
    );
    if (!c.isWindows) _open();
  }

  /// Linux and macOS: makes the files of the helper. It runs now, and has them
  /// in [_words] from their first moment on. So it closes them also when the
  /// isolate ends in here.
  void _open() {
    Pointer<Int32> ends = (_words + _pair).cast();
    try {
      int error = c.socketPair(ends, (_words + _made).cast());
      if (error != 0) throw c.noFile('waker', error);
      _outer = Poller.keptIn((_words + _outerFd).cast());
    } on Object {
      _over = true;
      _port.close();
      ready.complete();
      _words[_go] = -1;
      rethrow;
    }
    // The helper reads one end. A byte is a kick, the end of the file is the
    // stop: the finalizer of the other end needs only a close.
    int end = ends[0];
    _kick = _stop = ends[1];
    c.nonBlocking(end);
    c.nonBlocking(_stop);
    c.mark(_stop, _words.address);
    _words[_made] = 2;
    c.nativeCloser.attach(this, c.token(_stop), detach: this);
    _outer.set(end, c.epollIn, add: true, use: 0);
    _words[_go] = 1;
  }

  /// Linux and macOS: `time(&mark)` when the isolate ends. The VM runs the
  /// native finalizers in the order of their creation: after this one, all
  /// that [c.nativeCloser] has is closed.
  static final Object _markEnd = _newMark();

  static Object _newMark() {
    _EndMark mark = _EndMark();
    NativeFinalizer finalizer = NativeFinalizer(
      Native.addressOf<NativeFinalizerFunction>(_time),
    );
    finalizer.attach(mark, OpenFds.endMark(OpenFds.address).cast());
    return (mark, finalizer);
  }

  /// Linux and macOS: the helper of this isolate, or null
  static _Helper? _current;

  /// Windows: the helpers of this isolate. One of them has the table.
  static final Set<_Helper> _all = <_Helper>{};

  final Pointer<Int64> _words = calloc<Int64>(_wordCount);
  late final RawReceivePort _port;
  final Completer<void> ready = Completer<void>();

  /// the files (Windows: events) that kick and stop the helper
  late final int _kick;
  late final int _stop;

  /// Linux and macOS: has the pollers of the wakers
  late final Poller _outer;

  /// the wakers by the fd of their poller
  final Map<int, Waker> _wakers = <int, Waker>{};
  int _alive = 0;
  int _holds = 0;
  int _due = _never;
  bool _over = false;

  static Future<void> hold() async {
    _Helper helper = _current ??= _Helper();
    helper._holds++;
    helper.keepAlive(true);
    try {
      await helper.ready.future;
    } on Object {
      helper._holds--;
      rethrow;
    }
  }

  void release() {
    _holds--;
    keepAlive(false);
    _endUnused();
  }

  void keepAlive(bool on) {
    _alive += on ? 1 : -1;
    if (_alive == (on ? 1 : 0)) _port.keepIsolateAlive = on;
  }

  void join(Waker waker) {
    _wakers[waker._poller.fd] = waker;
    if (!c.isWindows) _outer.oneShot(waker._poller.fd, add: true);
  }

  void leave(Waker waker) {
    _wakers.remove(waker._poller.fd);
    if (c.isWindows) {
      _end();
    } else {
      _endUnused();
    }
  }

  /// how long a helper with no waker stays: a poller for one short job often
  /// comes after another one
  static const int _linger = 2000000;

  void _endUnused() {
    if (_wakers.isEmpty && _holds == 0) due(Timeline.now + _linger);
  }

  void _end() {
    if (!c.isWindows && !OpenFds.leave()) return _endUnused();
    _over = true;
    if (identical(_current, this)) _current = null;
    _port.close();
    if (!ready.isCompleted) ready.complete();
    if (c.isWindows) {
      _all.remove(this);
      if (_words[_table] != 0 && _all.isNotEmpty) _all.first._words[_table] = 1;
    }
    _words[_ended] = 1;
    // the helper closes its files and frees the words
    if (c.isWindows) {
      _stopper.detach(this);
      c.setWinEvent(_stop);
    } else {
      c.nativeCloser.detach(this);
      // the helper also sees this end when a child process has a copy
      c.shutdownWrite(_stop);
      c.close(_stop);
    }
  }

  static final Uint8List _byte = Uint8List(1);

  void armWindows() {
    _words[_armed] = 1;
    c.setWinEvent(_kick);
  }

  void due(int at) {
    if (at >= _due || _over) return;
    _due = at;
    _words[_told] = _never;
    _words[_dueAt] = at;
    // The helper looks at the word once a second: only a near time needs a
    // kick. So a usual timeout costs no call.
    if (at - Timeline.now >= _longest) return;
    if (c.isWindows) {
      c.setWinEvent(_kick);
    } else {
      c.write(_kick, _byte.address, 1);
    }
  }

  void _onMessage(Object? message) {
    if (_over) return;
    if (message is int && message >= 0) {
      // a late message for a stopped waker finds nothing, or one with the
      // same number: one more look at its sockets
      _wakers[message]?._onWake();
    } else if (message == _dueCame) {
      _due = _never;
      _words[_dueAt] = _never;
      if (_wakers.isEmpty && _holds == 0) return _end();
      for (Waker waker in _wakers.values.toList()) {
        if (!waker._stopped) waker._onDue?.call();
      }
    } else if (message == _sharedCame) {
      for (Waker waker in _wakers.values.toList()) {
        waker._onShared?.call();
      }
    } else if (!ready.isCompleted) {
      ready.complete();
    }
  }
}

// ---- the helper isolate ----

// What it sends: the number of a poller that has events, or one of these.
const int _running = -1;
const int _dueCame = -2;
const int _sharedCame = -3;

/// The longest sleep, in microseconds. ponytail: back in Dart once a second,
/// so the VM can end the helper at exit (an isolate blocked in native never
/// checks in, and the process would hang). It costs one thread wake a second.
const int _longest = 1000000;

class _Args {
  _Args(
    this.files,
    this.words,
    this.port,
    this.fds,
    this.shared,
    this.onIsolateEnd,
  );

  /// Windows: the events for the stop, a kick and the poller.
  final List<int> files;
  final int words;
  final SendPort port;

  /// the table of [OpenFds]
  final int fds;

  /// see [SharedEvent]
  final int shared;
  final void Function()? onIsolateEnd;
}

/// How long to sleep, in milliseconds. A due time that came goes to the port
/// once, see [_told].
int _sleep(Pointer<Int64> words, SendPort port) {
  int due = words[_dueAt];
  if (due == _never || due == words[_told]) return _longest ~/ 1000;
  int left = due - Timeline.now;
  if (left > _longest) return _longest ~/ 1000;
  // up, so that a time a bit in the future does not spin
  if (left > 0) return (left + 999) ~/ 1000;
  words[_told] = due;
  port.send(_dueCame);
  return _longest ~/ 1000;
}

void _wait(_Args args) {
  Pointer<Int64> words = Pointer<Int64>.fromAddress(args.words);
  Pointer<Int64> endMark = OpenFds.endMark(args.fds);
  try {
    // for the files of [_Helper._open]
    while (words[_go] == 0 && endMark.value == 0) {
      sleep(const Duration(microseconds: 200));
    }
    if (words[_go] == 1) _serve(args, words, endMark);
    // Not stopped: the isolate ended. One that ended before the start has
    // nothing in the table.
    if (words[_ended] == 0 && words[_go] != -1) OpenFds.closeAll(args.fds);
  } finally {
    _closeFiles(words, endMark);
    calloc.free(words);
  }
}

/// The last work of the helper: the isolate stopped it, or ended.
void _closeFiles(Pointer<Int64> words, Pointer<Int64> endMark) {
  Pointer<Int32> files = (words + _pair).cast();
  int outer = files[2];
  if (outer >= 0) c.close(outer);
  if (words[_made] == 0) return;
  // The isolate that stopped this helper closes the other one itself. Else a
  // finalizer closed it, or a kill came before that. Another file can have its
  // number now. The mark is not on that one.
  bool stopped = words[_ended] != 0 && endMark.value == 0;
  int other = files[1];
  if (!stopped && (words[_made] == 1 || c.hasMark(other, words.address))) {
    c.close(other);
  }
  c.close(files[0]);
}

/// Works until the isolate stops the helper or ends.
void _serve(_Args args, Pointer<Int64> words, Pointer<Int64> endMark) {
  args.port.send(_running);
  Pointer<Int32> files = (words + _pair).cast();
  int kicks = files[0];
  int outer = files[2];
  Pointer<Uint8> buf = calloc<Uint8>(Poller.bufSize);
  Uint8List bytes = Uint8List(64);
  int errors = 0;
  try {
    // The mark: a kill came in the middle of a stop, or another process has a
    // copy of the socket, so its end does not come.
    while (endMark.value == 0) {
      int n = Poller.waitBlocking(outer, buf, _sleep(words, args.port));
      if (n < 0) {
        // EINTR: a signal (the JIT profiler sends ~1000 a second). Another
        // error would come each time: then it must not spin.
        if (c.callError() != c.eIntr && ++errors > 1000) {
          sleep(const Duration(milliseconds: 50));
        }
        continue;
      }
      errors = 0;
      for (int i = 0; i < n; i++) {
        int id = Poller.waitedId(buf, i);
        if (id != kicks) {
          args.port.send(id);
          continue;
        }
        if (c.read(kicks, bytes) == 0) return;
      }
    }
  } finally {
    calloc.free(buf);
  }
}

/// Windows: waits for the stop and a kick. When it is armed, also for the
/// event of the poller (any socket event since its last poll) and the shared
/// one. A kick can also mean that a word changed.
void _waitWindows(_Args args) {
  args.port.send(_running);
  Pointer<Int64> words = Pointer<Int64>.fromAddress(args.words);
  // the stop first: the lowest index wins
  Pointer<IntPtr> events = calloc<IntPtr>(4);
  for (int i = 0; i < 3; i++) {
    events[i] = args.files[i];
  }
  events[3] = args.shared;
  try {
    while (true) {
      int ms = _sleep(words, args.port);
      int n = words[_armed] == 0
          ? 2
          : (args.shared != 0 && words[_takes] != 0 ? 4 : 3);
      int r = c.waitForObjects(n, events, 0, ms);
      if (r == 0) break;
      if (r == 2 || r == 3) {
        // off until the next arm. The shared event is an auto-reset one: it
        // woke only this helper.
        words[_armed] = 0;
        args.port.send(r == 2 ? args.files[2] : _sharedCame);
      } else if (r == 0xffffffff) {
        // WAIT_FAILED (a bad handle): no spin
        sleep(const Duration(milliseconds: 50));
      }
    }
    if (words[_ended] == 0) {
      // the isolate ended
      if (words[_left] == 0) args.onIsolateEnd?.call();
      if (words[_table] != 0) OpenFds.closeAll(args.fds);
    }
  } finally {
    for (int i = 0; i < 4; i++) {
      if (events[i] != 0) c.close(events[i]);
    }
    calloc.free(events);
    calloc.free(words);
  }
}

class _EndMark implements Finalizable {}

@Native<Void Function(Pointer<Void>)>(symbol: 'time')
external void _time(Pointer<Void> mark);

/// Windows: sets the event whose handle is the token.
final NativeFinalizer _stopper = NativeFinalizer(
  Native.addressOf<NativeFinalizerFunction>(_setEventToken),
);

@Native<Void Function(Pointer<Void>)>(symbol: 'SetEvent')
external void _setEventToken(Pointer<Void> event);
