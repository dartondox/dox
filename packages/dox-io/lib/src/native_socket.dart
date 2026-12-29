// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.
//
// The states and the order of the events are those of `_NativeSocket` in the
// Dart SDK (sdk/lib/_internal/vm/bin/socket_patch.dart), see LICENSE.

import 'dart:async';
import 'dart:ffi';
import 'dart:io'
    hide RawServerSocket, RawSocket, ServerSocket, Socket, SocketMessage;
import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/listener.dart';
import 'package:dox_io/open_fds.dart';
import 'package:dox_io/src/address.dart';
import 'package:dox_io/src/socket_loop.dart';

/// Gets what happens on a [NativeSocket].
abstract interface class SocketEvents {
  /// bytes to read, or for a listening socket a new client
  void onRead();

  /// Room to write. It comes one time for each [NativeSocket.setListening].
  void onWrite();

  /// the other side sends no more, and all its bytes were read
  void onReadClosed();

  /// The socket failed. It closes after this call.
  void onError(Object error, StackTrace? stack);

  /// the socket is closed
  void onDestroyed();
}

/// A stream socket of the OS, non-blocking: one that connects, one that is
/// connected, or one that listens. `RawSocket` and
/// `RawServerSocket` are on top of it.
final class NativeSocket implements Finalizable {
  NativeSocket._(
    this.fd,
    this.address, {
    this.isListening = false,
    this._listener,
  }) {
    _isClosedWrite = isListening;
    // the socket closes when nothing holds this object, or the isolate ends
    if (_listener != null) return;
    if (isListening) {
      OpenFds.hand(fd);
      c.nativeCloser.attach(this, c.token(fd), detach: this);
      OpenFds.handed(fd);
    } else {
      c.closer.attach(this, c.token(fd), detach: this);
    }
  }

  /// A socket for the fd of a connected socket that this object owns now.
  factory NativeSocket.of(int fd, InternetAddress address) {
    c.startup();
    c.nonBlocking(fd);
    return NativeSocket._(fd, address);
  }

  /// Starts a connect to [address]. An [OSError] when it fails at once.
  factory NativeSocket.connect(
    InternetAddress address,
    int port,
    InternetAddress? source,
    int sourcePort,
  ) {
    Uint8List target = SocketAddress.encode(address, port);
    Uint8List? from = source == null
        ? null
        : SocketAddress.encode(source, sourcePort);
    // it has a finalizer before the connect: a kill can come at any time
    NativeSocket socket = NativeSocket._(_create(address), address)
      // the first room to write says that it is up
      ..isConnecting = true;
    int fd = socket.fd;
    int error = 0;
    if (from != null) {
      if (!c.isWindows && source!.type != InternetAddressType.unix) {
        c.setOption(fd, c.solSocket, c.soReuseAddr, _one);
      }
      error = c.bindTo(fd, from);
    }
    if (error == 0) error = c.connectTo(fd, target);
    if (error != 0) {
      socket._discard();
      throw osError(_connectError(error));
    }
    Uint8List? name = c.localName(fd);
    if (name != null) socket._localPort = SocketAddress.portOf(name);
    return socket;
  }

  static int _create(InternetAddress address) {
    // first: with no file left it throws, and no socket is open then
    SocketLoop.current;
    int fd = c.streamSocket(SocketAddress.familyOf(address));
    return fd < 0 ? throw osError(c.errno()) : fd;
  }

  /// Closes a socket that nothing uses yet.
  void _discard() {
    if (isListening) {
      // From here on [fd] is a socket with no port, that no other isolate has:
      // a kill can leave it to the helper, which closes it a bit later.
      int blank = c.isWindows ? -1 : c.socket(c.afUnix);
      bool alone = blank >= 0 && c.duplicateOnto(blank, fd);
      if (blank >= 0) c.closeSocket(blank);
      if (alone) {
        OpenFds.hand(fd);
      } else {
        // ponytail: with no file left, a kill in here leaves [fd] open. No mark:
        // it can still be the socket that listens, and its clients would get it.
        c.stopListening(fd);
      }
      c.nativeCloser.detach(this);
      if (alone) {
        OpenFds.add(fd);
        OpenFds.handed(fd);
      }
    } else {
      c.closer.detach(this);
    }
    c.closeSocket(fd);
  }

  /// A socket that listens. An [OSError] when it fails.
  factory NativeSocket.listen(
    InternetAddress address,
    int port,
    int backlog,
    bool v6Only,
    bool shared,
  ) {
    NativeSocket socket;
    if (c.isWindows && shared) {
      socket = _listenShared(address, port, backlog, v6Only);
    } else {
      socket = shared
          ? locked(() => _listen(address, port, backlog, v6Only, true))
          : _listen(address, port, backlog, v6Only, false);
    }
    if (address.type != InternetAddressType.unix) socket.port;
    socket._join(0);
    return socket;
  }

  static NativeSocket _listen(
    InternetAddress address,
    int port,
    int backlog,
    bool v6Only,
    bool shared,
  ) {
    Uint8List name = SocketAddress.encode(address, port);
    bool unix = address.type == InternetAddressType.unix;
    // it has a finalizer before it listens: a kill can come at any time
    NativeSocket socket =
        NativeSocket._(_create(address), address, isListening: true)
          .._shared = shared
          .._v6Only = v6Only;
    int fd = socket.fd;
    int error = _bind(fd, address, name, backlog, v6Only);
    if (error == 0) {
      if (port == 0 && !unix && socket.port == 65535) {
        // some browsers do not open this port: take another one. This socket
        // stays open until then, else the OS can give the port again.
        try {
          return _listen(address, port, backlog, v6Only, shared);
        } finally {
          socket._discard();
        }
      }
      if (shared) c.setOption(fd, c.solSocket, plainMark, _one);
      return socket;
    }
    bool named = port != 0 || unix;
    if (named && shared && dupListener(name, fd, plainMark)) {
      if (!_otherV6Only(fd, address, name, v6Only)) return socket;
      socket._discard();
      throw _v6OnlyError;
    }
    socket._discard();
    throw named ? _bindError(error, address, name) : osError(error);
  }

  /// Binds [fd] to [name] and listens: 0, or the error.
  static int _bind(
    int fd,
    InternetAddress address,
    Uint8List name,
    int backlog,
    bool v6Only,
  ) {
    if (address.type != InternetAddressType.unix) {
      c.setOption(
        fd,
        c.solSocket,
        c.isWindows ? c.soExclusiveAddrUse : c.soReuseAddr,
        _one,
      );
    }
    if (address.type == InternetAddressType.IPv6) {
      c.setOption(fd, c.ipprotoIpv6, c.ipv6V6Only, v6Only ? _one : _zero);
    }
    int error = c.bindTo(fd, name);
    return error == 0
        ? c.listenOn(fd, backlog > 0 ? backlog : _maxBacklog)
        : error;
  }

  static const OSError _v6OnlyError = OSError(
    'The v6Only flag to bind() needs to be the same if binding multiple times '
    'on the same (address, port) combination.',
  );

  /// The error of a bind to [name]. It says more when a socket of this process
  /// (Windows: of this isolate) has the address.
  static OSError _bindError(
    int error,
    InternetAddress address,
    Uint8List name,
  ) {
    bool unix = address.type == InternetAddressType.unix;
    if (c.isWindows ? _hereOn(address, name) != null : hasListener(name)) {
      return OSError(
        'The shared flag to bind() needs to be `true` if binding multiple '
        'times on the same ${unix ? 'path' : '(address, port) combination'}.',
      );
    }
    return unix && error == _inUse
        ? const OSError('File exists with given unix domain address')
        : osError(error);
  }

  /// the socket of this isolate that listens on [name], the sockaddr of
  /// [address]
  static NativeSocket? _hereOn(InternetAddress address, Uint8List name) {
    int port = SocketAddress.portOf(name);
    for (NativeSocket other in _listening) {
      if (other._localPort == port && other.address == address) return other;
    }
    return null;
  }

  static bool _otherV6Only(
    int fd,
    InternetAddress address,
    Uint8List name,
    bool v6Only,
  ) {
    if (address.type == InternetAddressType.IPv6 &&
        address.rawAddress.every(_isZero)) {
      Uint8List value = Uint8List(4);
      c.getOption(fd, c.ipprotoIpv6, c.ipv6V6Only, value);
      return (value[0] != 0) != v6Only;
    }
    // The OS has no such option for IPv4, and Linux sets it for each address
    // that is not `::`. Only this isolate knows it.
    return (_hereOn(address, name)?._v6Only ?? v6Only) != v6Only;
  }

  static bool _isZero(int byte) => byte == 0;

  /// Windows: a socket that several isolates share, see [SharedListener].
  static NativeSocket _listenShared(
    InternetAddress address,
    int port,
    int backlog,
    bool v6Only,
  ) {
    SharedListener listener;
    try {
      listener = SharedListener.open(
        address,
        port,
        backlog,
        3,
        (InternetAddress? _, int port, int backlog) =>
            _createShared(address, port, backlog, v6Only),
      );
    } on SocketException catch (e) {
      throw e.osError ?? OSError(e.message);
    }
    Uint8List name = SocketAddress.encode(address, listener.port);
    if (_otherV6Only(listener.fd, address, name, v6Only)) {
      listener
        ..release()
        ..giveBack(close: true);
      throw _v6OnlyError;
    }
    return NativeSocket._(
        listener.fd,
        address,
        isListening: true,
        listener: listener,
      )
      .._localPort = listener.port
      .._loop = SocketLoop(listener: listener)
      .._shared = true
      .._v6Only = v6Only;
  }

  static ({int fd, int port}) _createShared(
    InternetAddress address,
    int port,
    int backlog,
    bool v6Only,
  ) {
    Uint8List name = SocketAddress.encode(address, port);
    int fd = _create(address);
    int error = _bind(fd, address, name, backlog, v6Only);
    if (error != 0) {
      c.closeSocket(fd);
      throw port == 0 && address.type != InternetAddressType.unix
          ? osError(error)
          : _bindError(error, address, name);
    }
    if (port != 0 || address.type == InternetAddressType.unix) {
      return (fd: fd, port: port);
    }
    int bound = SocketAddress.portOf(c.localName(fd)!);
    if (bound != 65535) return (fd: fd, port: bound);
    // see [_listen]
    try {
      return _createShared(address, port, backlog, v6Only);
    } finally {
      c.closeSocket(fd);
    }
  }

  /// EADDRINUSE
  static final int _inUse = c.isWindows
      ? 10048
      : c.isMac
      ? 48
      : 98;

  static final Uint8List _one = Uint8List(4)..[0] = 1;
  static final Uint8List _zero = Uint8List(4);

  /// SOMAXCONN
  static final int _maxBacklog = c.isWindows
      ? 0x7fffffff
      : c.isMac
      ? 128
      : 4096;

  /// Windows: dart:io connects with ConnectEx, which has other codes for the
  /// same errors (refused, timed out, no network, no host).
  static int _connectError(int error) => switch (error) {
    10061 when c.isWindows => 1225,
    10060 when c.isWindows => 121,
    10051 when c.isWindows => 1231,
    10065 when c.isWindows => 1232,
    _ => error,
  };

  /// the sockets of this isolate that listen
  static final Set<NativeSocket> _listening = <NativeSocket>{};

  /// the number that the OS has for the socket
  final int fd;

  /// the address of the connect or the bind
  final InternetAddress address;
  final bool isListening;

  /// Windows: the socket belongs to several isolates
  final SharedListener? _listener;
  SocketLoop? _loop;

  /// For the loop: the number that its poller has for this socket (see
  /// `Poller.newUse`).
  int pollUse = 0;

  /// The connect goes on. For the [SocketLoop] of Windows.
  bool isConnecting = false;

  /// Gets the events. Set it before [setListening].
  SocketEvents? events;

  /// see [_restAccept]
  bool _resting = false;

  bool _shared = false;
  bool _v6Only = false;

  /// The socket has more than one fd: this one leaves the poller itself.
  bool duplicated = false;

  int _localPort = 0;

  /// [close] was called
  bool isClosing = false;

  /// the other side sends no more. There can be bytes to read.
  bool isClosedRead = false;

  /// [SocketEvents.onReadClosed] came
  bool get isReadClosedSent => _closedReadEventSent;
  bool _closedReadEventSent = false;
  bool _isClosedWrite = false;
  final Completer<void> _closed = Completer<void>.sync();

  bool _sendReadEvents = false;
  bool _readEventIssued = false;

  /// there was something to read, and no read found the end of it
  bool _readable = false;

  bool _sendWriteEvents = false;
  bool _writeEventIssued = false;

  /// There is room to write. Not known before the first event or write. False
  /// after a write that the OS did not take whole.
  bool _writable = false;

  /// the epoll bits that the poller has now
  int _interest = 0;
  bool _inPoller = false;
  static const int _reads = c.epollIn | c.epollRdHup;

  /// the scratch buffer for reads: most reads are smaller
  static final Uint8List _buffer = Uint8List(64 * 1024);

  /// the most bytes of one read with no count
  static const int _maxRead = 4 * 1024 * 1024;

  /// Which events come. A read event comes again until all bytes are read, a
  /// write event only one time.
  void setListening({required bool read, required bool write}) {
    if (isClosing) return;
    _sendReadEvents = read;
    _sendWriteEvents = write;
    if (read && !isListening && !isClosedRead) _lookForBytes(write);
    if (read) _issueRead();
    if (write) _issueWrite();
    _ask();
  }

  /// Bytes that wait give their event before the one for the room to write, as
  /// in dart:io. There, that is so for a socket that had events before, and on
  /// macOS also for a new client that wrote nothing.
  void _lookForBytes(bool write) {
    if (_loop == null ? c.isMac && !_writable : write && _writable) {
      _readable = _readable || c.available(fd) > 0;
    }
  }

  /// Asks the poller for the events that it does not give yet.
  void _ask() {
    int want = _wanted();
    if (_loop == null) want |= _soon();
    // Only what is new goes to the poller. What is not wanted any more goes
    // off when an event comes: a short pause costs no call.
    if (_inPoller ? want & ~_interest != 0 : _loop == null || want != 0) {
      _watch(want);
    }
  }

  /// A new socket: the app most often reads next, so this is no second change.
  /// It goes off at the first bytes when the app does not.
  int _soon() => isListening || isConnecting || isClosedRead ? 0 : _reads;

  int _wanted() {
    int want = 0;
    if (isListening) {
      if (_sendReadEvents && !_resting) want = c.epollIn;
    } else if (!isClosedRead) {
      want = _sendReadEvents ? _reads : c.epollRdHup;
    } else if (c.isMac) {
      // An error can come after the end. Linux and Windows always tell it.
      want = c.epollRdHup;
    }
    if (_sendWriteEvents && !_writable && !_isClosedWrite) want |= c.epollOut;
    return want;
  }

  void _watch(int want) {
    if (_loop == null) return _join(want);
    _interest = want;
    _loop!.change(this, want, add: !_inPoller);
    _inPoller = true;
  }

  void _join(int want) {
    _interest = want;
    _inPoller = true;
    if (isListening) _listening.add(this);
    (_loop ??= SocketLoop.current).join(this, want);
  }

  /// For [SocketLoop]: the connect or the socket failed.
  void failed(int error) {
    OSError reason = osError(_connectError(error));
    _report(reason, null, reason.message);
  }

  /// For [SocketLoop]: [events] are epoll bits.
  void onEvents(int events) {
    if (isClosing) return;
    bool connects = isConnecting;
    bool hangUp = events & c.epollHup != 0;
    if (hangUp || events & c.epollErr != 0) {
      int error = c.socketError(fd);
      // Windows: a reset is an end, as in dart:io. A connect that failed is
      // the only error.
      if (error != 0 && !(c.isWindows && error == 10054)) {
        return failed(error);
      }
    }
    if (isListening) {
      if (events & c.epollIn != 0) this.events?.onRead();
    } else {
      _onStream(events, hangUp);
    }
    if (isClosing) return;
    int want = _wanted();
    if (connects) want |= _soon();
    if (want == 0 && hangUp) {
      // the poller gives a hang-up always, also when nothing is wanted
      _loop!.ignore(this);
      _inPoller = false;
      _interest = 0;
    } else if (want != _interest) {
      _watch(want);
    }
  }

  void _onStream(int events, bool hangUp) {
    bool readable = events & c.epollIn != 0;
    // macOS: with no read event, the hang-up is of our side
    bool ended = events & c.epollRdHup != 0 || hangUp && (readable || !c.isMac);
    if (!isClosedRead && (readable || ended)) {
      if (c.isWindows && !ended) ended = _endedOnWindows();
      if (ended) {
        _endRead();
      } else {
        _readable = true;
        _issueRead();
      }
    }
    if (events & c.epollOut != 0) {
      isConnecting = false;
      _writable = true;
      _writeNow();
    }
  }

  /// Windows: WSAPoll says "read" for the end of the stream too.
  bool _endedOnWindows() {
    if (c.available(fd) > 0) return false;
    int got = c.peek(fd);
    return got == 0 || got < 0 && !c.isWait(c.errno());
  }

  void _endRead() {
    isClosedRead = true;
    // the bytes that are left get no event of the poller
    _readable = c.available(fd) > 0;
    _issueRead();
  }

  bool get _hasReadEvent =>
      _readable || isClosedRead && !_closedReadEventSent && !isListening;

  void _issueRead() {
    if (_readEventIssued || !_hasReadEvent) return;
    _readEventIssued = true;
    scheduleMicrotask(_readNow);
  }

  void _readNow() {
    _readEventIssued = false;
    // The end of the stream comes only while read events are on. So a socket
    // does not close before the app read all of it.
    if (isClosing || !_sendReadEvents) return;
    if (_readable) {
      events?.onRead();
      if (!isClosing) _issueRead();
    } else if (isClosedRead && !_closedReadEventSent) {
      if (_isClosedWrite) unawaited(close());
      SocketEvents? events = this.events;
      if (events == null) return;
      _closedReadEventSent = true;
      events.onReadClosed();
    }
  }

  void _issueWrite() {
    if (_writeEventIssued || !_writable) return;
    _writeEventIssued = true;
    scheduleMicrotask(_writeNow);
  }

  void _writeNow() {
    _writeEventIssued = false;
    if (!_writable || isClosing || !_sendWriteEvents) return;
    _sendWriteEvents = false;
    events?.onWrite();
  }

  /// the bytes that can be read now
  int get available => isClosing ? 0 : c.available(fd);

  /// Up to [count] bytes, or null when there are none.
  Uint8List? read(int? count) {
    if (count != null && count <= 0) {
      throw ArgumentError('Illegal length $count');
    }
    if (isClosing) return null;
    int first = count != null && count < _buffer.length
        ? count
        : _buffer.length;
    int got = c.recv(fd, _buffer, first);
    if (got <= 0) return _readNothing(got);
    Uint8List data = got == _buffer.length && got != count
        ? _readMore(count)
        : _buffer.sublist(0, got);
    // more bytes give a new event of the poller, but not after the end
    if (isClosedRead || data.length == count) {
      _readable = c.available(fd) > 0;
    } else {
      _readable = false;
    }
    return data;
  }

  Null _readNothing(int got) {
    _readable = false;
    if (got == 0) {
      if (!isClosedRead) _endRead();
      return;
    }
    int error = c.errno();
    if (!c.isWait(error)) {
      _report(osError(error), StackTrace.current, 'Read failed');
    }
  }

  /// For a read that is not [read]: it asked for [size] bytes and got [got].
  /// False when it failed.
  bool received(int got, int size) {
    if (got > 0) {
      _readable = c.available(fd) > 0;
      return true;
    }
    if (size == 0) return got == 0;
    int error = got < 0 ? c.errno() : 0;
    _readable = false;
    if (got == 0 && !isClosedRead) _endRead();
    if (error == 0 || c.isWait(error)) return true;
    _report(osError(error), StackTrace.current, 'Read failed');
    return false;
  }

  /// The scratch buffer is full: the rest goes to its place with no copy.
  Uint8List _readMore(int? count) {
    int full = _buffer.length;
    int most = (count ?? _maxRead) - full;
    int left = c.available(fd);
    if (left > most) left = most;
    if (left == 0) return _buffer.sublist(0, full);
    Uint8List data = Uint8List(full + left)..setRange(0, full, _buffer);
    int got = c.recv(fd, Uint8List.sublistView(data, full), left);
    if (got < 0) {
      // An error comes again at the next read. This one is not for the next
      // call that fails.
      c.errno();
      got = 0;
    }
    return got == left ? data : data.sublist(0, full + got);
  }

  /// The bytes of [buffer] that the OS took: 0 when it has no room, or on an
  /// error (that one goes to [events]).
  int write(List<int> buffer, int offset, int? count) {
    count = checkRange(buffer, offset, count);
    if (isClosing || count == 0) return 0;
    Uint8List data;
    if (buffer is Uint8List) {
      data = Uint8List.sublistView(buffer, offset, offset + count);
    } else {
      data = Uint8List(count)..setRange(0, count, buffer, offset);
    }
    return sent(c.sendPart(fd, data), count, 'Write failed');
  }

  /// The count of bytes from [offset]. A [RangeError] for bytes that [buffer]
  /// does not have.
  static int checkRange(List<int> buffer, int offset, int? count) {
    if (count == null) {
      if (offset > buffer.length) throw RangeError.value(offset);
      count = buffer.length - offset;
    }
    if (offset < 0) throw RangeError.value(offset);
    if (count < 0) throw RangeError.value(count);
    if (offset + count > buffer.length) throw RangeError.value(offset + count);
    return count;
  }

  /// A send of [count] bytes gave [result].
  int sent(int result, int count, String failure) {
    // Windows takes a part (see [c.sendPart]) and tells of new room only after
    // a send that found none.
    _writable = c.isWindows ? result >= 0 : result == count;
    // the event that waits in a microtask does not come now
    if (!_writable && _sendWriteEvents) _ask();
    if (result >= 0) return result;
    int error = c.errno();
    // Windows: two lost codes can hide this error (see [c.probedError]). No
    // write after our own shutdown waits: no event would come for it.
    if (c.isWindows && _isClosedWrite && c.isWait(error)) error = c.wsaShutdown;
    if (!c.isWait(error)) {
      StackTrace stack = StackTrace.current;
      scheduleMicrotask(() => _report(osError(error), stack, failure));
    }
    return 0;
  }

  static final Uint8List _peer = Uint8List(128);
  static final Uint32List _peerSize = Uint32List(1);

  /// A new client, or null when none waits.
  NativeSocket? accept() {
    if (isClosing) return null;
    _peerSize[0] = _peer.length;
    int client = c.accept(fd, _peer, _peerSize);
    if (client < 0) {
      int error = c.errno();
      if (error == c.eMFile || error == c.eNFile) _restAccept();
      return null;
    }
    return NativeSocket._(client, address).._localPort = _localPort;
  }

  /// The process has no fd left: the client stays ready, so the loop would
  /// turn with no rest. ponytail: a fixed 100 ms.
  void _restAccept() {
    if (_resting) return;
    _resting = true;
    _watch(0);
    Zone.root.createTimer(const Duration(milliseconds: 100), _resumeAccept);
  }

  void _resumeAccept() {
    _resting = false;
    if (!isClosing) _watch(_wanted());
  }

  /// other isolates take clients of this socket too
  bool get isShared => _shared;

  int get port {
    if (address.type == InternetAddressType.unix) return 0;
    if (_localPort != 0) return _localPort;
    _checkOpen();
    Uint8List? name = c.localName(fd);
    if (name == null) throw osError(c.errno());
    return _localPort = SocketAddress.portOf(name);
  }

  int get remotePort {
    if (address.type == InternetAddressType.unix) return 0;
    return SocketAddress.portOf(_remote());
  }

  InternetAddress get remoteAddress => SocketAddress.decode(_remote());

  Uint8List _remote() {
    _checkOpen();
    return c.peerName(fd) ?? (throw osError(c.errno()));
  }

  void setOption(int level, int option, Uint8List value) {
    _checkOpen();
    int error = c.setOption(fd, level, option, value);
    if (error != 0) throw osError(error);
  }

  void getOption(int level, int option, Uint8List value) {
    _checkOpen();
    int error = c.getOption(fd, level, option, value);
    if (error != 0) throw osError(error);
  }

  void _checkOpen() {
    if (isClosing) throw const SocketException.closed();
  }

  void shutdown(SocketDirection direction) {
    switch (direction) {
      case SocketDirection.receive:
        _shutdownRead();
      case SocketDirection.send:
        _shutdownWrite();
      default:
        unawaited(close());
    }
  }

  void _shutdownWrite() {
    if (isClosing) return;
    if (_closedReadEventSent) {
      unawaited(close());
    } else {
      c.shutdown(fd, 1);
    }
    _isClosedWrite = true;
  }

  void _shutdownRead() {
    if (isClosing) return;
    if (_isClosedWrite) {
      unawaited(close());
    } else {
      c.shutdown(fd, 0);
    }
    isClosedRead = true;
    // The end comes only after the bytes that are left. Those of a socket that
    // had no events yet do not come, as in dart:io.
    _readable = _loop != null && c.available(fd) > 0;
    _issueRead();
  }

  /// Closes the socket. Done when [SocketEvents.onDestroyed] came.
  Future<void> close() {
    if (isClosing) return _closed.future;
    isClosing = true;
    SocketLoop loop = _loop ?? SocketLoop.current;
    loop.leave(this, shared: _shared || duplicated);
    if (isListening) _listening.remove(this);
    if (_listener != null) {
      bool last = _listener.release();
      _listener.giveBack(close: true);
      if (last) _deletePath();
    } else {
      Uint8List? name = isListening ? c.localName(fd) : null;
      _discard();
      // the file of a Unix socket goes with the last socket that listens on it
      if (isListening && !(_shared && name != null && _othersOn(name))) {
        _deletePath();
      }
    }
    SocketLoop.current.destroyLater(this);
    return _closed.future;
  }

  bool _othersOn(Uint8List name) =>
      address.type == InternetAddressType.unix && hasListener(name);

  void _deletePath() {
    if (address.type != InternetAddressType.unix) return;
    if (c.isLinux && address.address.startsWith('@')) return;
    if (!c.isWindows) return c.unlink(address.address);
    try {
      File(address.address).deleteSync();
    } on FileSystemException {
      // it is gone
    }
  }

  /// For [SocketLoop], in the turn after [close].
  void onDestroyed() {
    _closed.complete();
    events?.onDestroyed();
  }

  void _report(OSError error, StackTrace? stack, String message) {
    events?.onError(
      SocketException(
        message,
        osError: error,
        address: address,
        port: _localPort,
      ),
      stack,
    );
    // an error closes the socket always
    unawaited(close());
  }
}
