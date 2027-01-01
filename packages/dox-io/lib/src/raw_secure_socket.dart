// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.
//
// The states, the events and the errors are those of `_RawSecureSocket` and
// `RawSecureServerSocket` in the Dart SDK (sdk/lib/io/secure_socket.dart and
// secure_server_socket.dart), see LICENSE.

import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:dox_io/src/handles.dart';
import 'package:dox_io/src/native_socket.dart';
import 'package:dox_io/src/raw_socket.dart';
import 'package:dox_io/src/security_context.dart';
import 'package:dox_io/tls.dart';

/// The `RawSecureSocket` of `dart:io`, with the TLS of this package.
///
/// It is also a `RawSecureSocket` of `dart:io`: you can give it to code that
/// asks for one.
abstract interface class RawSecureSocket
    implements RawSocket, io.RawSecureSocket {
  /// See `RawSecureSocket.connect` of `dart:io`.
  static Future<RawSecureSocket> connect(
    dynamic host,
    int port, {
    io.SecurityContext? context,
    bool Function(io.X509Certificate certificate)? onBadCertificate,
    void Function(String line)? keyLog,
    List<String>? supportedProtocols,
    Duration? timeout,
  }) {
    TlsRawSocket.check(host, port);
    return RawSocket.connect(host, port, timeout: timeout).then(
      (RawSocket socket) => secure(
        socket,
        context: context,
        onBadCertificate: onBadCertificate,
        keyLog: keyLog,
        supportedProtocols: supportedProtocols,
      ),
    );
  }

  /// See `RawSecureSocket.startConnect` of `dart:io`.
  static Future<RawSecureConnectionTask> startConnect(
    dynamic host,
    int port, {
    io.SecurityContext? context,
    bool Function(io.X509Certificate certificate)? onBadCertificate,
    void Function(String line)? keyLog,
    List<String>? supportedProtocols,
  }) => RawSocket.startConnect(host, port).then(
    (RawConnectionTask task) => RawSecureConnectionTask._(
      task,
      task.socket.then(
        (RawSocket socket) => secure(
          socket,
          context: context,
          onBadCertificate: onBadCertificate,
          keyLog: keyLog,
          supportedProtocols: supportedProtocols,
        ),
      ),
    ),
  );

  /// See `RawSecureSocket.secure` of `dart:io`.
  static Future<RawSecureSocket> secure(
    io.RawSocket socket, {
    StreamSubscription<io.RawSocketEvent>? subscription,
    dynamic host,
    io.SecurityContext? context,
    bool Function(io.X509Certificate certificate)? onBadCertificate,
    void Function(String line)? keyLog,
    List<String>? supportedProtocols,
  }) {
    socket
      ..readEventsEnabled = false
      ..writeEventsEnabled = false;
    host ??= socket.address.host;
    TlsRawSocket.check(host, socket.port);
    return TlsRawSocket(
      socket,
      host is io.InternetAddress ? host.host : host as String,
      subscription: subscription,
      context: context,
      onBadCertificate: onBadCertificate,
      keyLog: keyLog,
      supportedProtocols: supportedProtocols,
    )._handshakeDone.future;
  }

  /// See `RawSecureSocket.secureServer` of `dart:io`.
  static Future<RawSecureSocket> secureServer(
    io.RawSocket socket,
    io.SecurityContext? context, {
    StreamSubscription<io.RawSocketEvent>? subscription,
    List<int>? bufferedData,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
    List<String>? supportedProtocols,
  }) {
    socket
      ..readEventsEnabled = false
      ..writeEventsEnabled = false;
    // it throws when the socket is closed
    socket.remotePort;
    return TlsRawSocket(
      socket,
      null,
      subscription: subscription,
      context: context,
      bufferedData: bufferedData,
      request: requestClientCertificate || requireClientCertificate,
      require: requireClientCertificate,
      supportedProtocols: supportedProtocols,
    )._handshakeDone.future;
  }

  @override
  Future<RawSecureSocket> close();
}

/// A connect of a [RawSecureSocket] that you can stop.
///
/// It has the members of a `ConnectionTask<RawSecureSocket>` of `dart:io`, but
/// it is not one: only `dart:io` can make a `ConnectionTask` for a raw socket.
final class RawSecureConnectionTask {
  RawSecureConnectionTask._(this._task, this.socket);

  final RawConnectionTask _task;

  /// The socket, after its handshake. After [cancel], a `SocketException`.
  final Future<RawSecureSocket> socket;

  /// Stops the connect. As in `dart:io`, it does not stop a handshake.
  void cancel() => _task.cancel();
}

/// The `RawSecureServerSocket` of `dart:io`, on the sockets of this package.
final class RawSecureServerSocket extends Stream<RawSecureSocket> {
  RawSecureServerSocket._(
    this._socket,
    this._context,
    this.requestClientCertificate,
    this.requireClientCertificate,
    this.supportedProtocols,
  ) {
    _controller
      ..onListen = _start
      ..onPause = _pause
      ..onResume = _resume
      ..onCancel = close;
  }

  /// See `RawSecureServerSocket.bind` of `dart:io`.
  static Future<RawSecureServerSocket> bind(
    dynamic address,
    int port,
    io.SecurityContext? context, {
    int backlog = 0,
    bool v6Only = false,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
    List<String>? supportedProtocols,
    bool shared = false,
  }) =>
      RawServerSocket.bind(
        address,
        port,
        backlog: backlog,
        v6Only: v6Only,
        shared: shared,
      ).then(
        (RawServerSocket socket) => RawSecureServerSocket._(
          socket,
          context,
          requestClientCertificate,
          requireClientCertificate,
          supportedProtocols,
        ),
      );

  final RawServerSocket _socket;
  final io.SecurityContext? _context;
  final bool requestClientCertificate;
  final bool requireClientCertificate;

  /// As in `dart:io`, it has no effect: a server uses the protocols of its
  /// context.
  final List<String>? supportedProtocols;
  final StreamController<RawSecureSocket> _controller =
      StreamController<RawSecureSocket>(sync: true);
  StreamSubscription<RawSocket>? _subscription;
  bool _closed = false;

  @override
  StreamSubscription<RawSecureSocket> listen(
    void Function(RawSecureSocket event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _controller.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  /// The port used by this socket.
  int get port => _socket.port;

  /// The address used by this socket.
  io.InternetAddress get address => _socket.address;

  /// Closes the socket. The future completes when it is closed.
  Future<RawSecureServerSocket> close() {
    _closed = true;
    return _socket.close().then((_) => this);
  }

  Future<void> _secure(RawSocket client) async {
    try {
      client.remotePort;
    } on Object {
      // it is closed already
      return;
    }
    try {
      RawSecureSocket socket = await RawSecureSocket.secureServer(
        client,
        _context,
        requestClientCertificate: requestClientCertificate,
        requireClientCertificate: requireClientCertificate,
        supportedProtocols: supportedProtocols,
      );
      if (_closed) {
        unawaited(socket.close());
      } else {
        _controller.add(socket);
      }
    } on Object catch (error, stack) {
      if (!_closed) _controller.addError(error, stack);
    }
  }

  void _start() => _subscription = _socket.listen(
    _secure,
    onError: _controller.addError,
    onDone: _controller.close,
  );

  void _pause() => _subscription!.pause();

  void _resume() => _subscription!.resume();
}

enum _State { handshake, connected, closed }

/// TLS on top of a [io.RawSocket].
final class TlsRawSocket extends Stream<io.RawSocketEvent>
    implements RawSecureSocket {
  /// With [_host] it is a client: the certificate of the server must be for that
  /// name or address. Else it is a server. [ready]: the side of the client, in
  /// place of a [context].
  TlsRawSocket(
    this._socket,
    this._host, {
    StreamSubscription<io.RawSocketEvent>? subscription,
    io.SecurityContext? context,
    List<int>? bufferedData,
    bool request = false,
    bool require = false,
    this._onBadCertificate,
    this._keyLog,
    List<String>? supportedProtocols,
    Tls? ready,
  }) {
    _controller
      ..onListen = _schedule
      ..onPause = _onPauseChange
      ..onResume = _onPauseChange;
    if (bufferedData != null) _records = Uint8List.fromList(bufferedData);
    if (subscription != null && subscription.isPaused) {
      unawaited(_socket.close());
      throw ArgumentError('Subscription passed to TLS upgrade is paused');
    }
    _socket
      ..readEventsEnabled = true
      ..writeEventsEnabled = false;
    if (subscription == null) {
      _subscription = _socket.listen(
        _onEvent,
        onError: _onSocketError,
        onDone: _onSocketDone,
      );
    } else {
      _subscription = subscription
        ..onData(_onEvent)
        ..onError(_onSocketError)
        ..onDone(_onSocketDone);
      // the event of its end came before
      if (_isEnded(_socket)) _socketEnded = true;
    }
    try {
      _tls = ready;
      if (ready == null) {
        TlsContext tls = SecurityContext.tlsOf(context);
        _tls = _host == null
            ? Tls.server(tls, request: request, require: require)
            : _client(tls, _host, supportedProtocols);
      }
      _advance();
    } on Object catch (error, stack) {
      _fail(error, stack);
    }
  }

  /// Done after the handshake.
  Future<RawSecureSocket> get connected => _handshakeDone.future;

  static bool _isEnded(io.RawSocket socket) => switch (socket) {
    NativeRawSocket(:NativeSocket native) => native.isReadClosedSent,
    TlsRawSocket() => socket._closedRead,
    _ => false,
  };

  Tls _client(TlsContext context, String host, List<String>? protocols) {
    io.InternetAddress? ip = io.InternetAddress.tryParse(host);
    Uint8List? list = protocols == null || protocols.isEmpty
        ? null
        : TlsContext.encodeAlpn(protocols);
    Tls tls = Tls.client(
      context,
      ip == null ? utf8.encode(host) : ip.rawAddress,
      ip: ip != null,
      asks: _onBadCertificate != null,
      keyLog: _keyLog != null,
    );
    if (list != null) tls.protocols = list;
    return tls;
  }

  /// Throws an [ArgumentError] as `dart:io` does.
  static void check(Object? host, int port) {
    if (host is! String && host is! io.InternetAddress) {
      throw ArgumentError('host is not a String or an InternetAddress');
    }
    if (port < 0 || port > 65535) {
      throw ArgumentError('requestedPort is not in the range 0..65535');
    }
  }

  final io.RawSocket _socket;
  late final StreamSubscription<io.RawSocketEvent> _subscription;
  final String? _host;
  final bool Function(io.X509Certificate certificate)? _onBadCertificate;
  final void Function(String line)? _keyLog;
  final Completer<RawSecureSocket> _handshakeDone =
      Completer<RawSecureSocket>();
  final Completer<RawSecureSocket> _closeDone = Completer<RawSecureSocket>();
  final StreamController<io.RawSocketEvent> _controller =
      StreamController<io.RawSocketEvent>(sync: true);

  /// null before it starts, and when this socket is closed
  Tls? _tls;
  _State _state = _State.handshake;

  /// the system checks the certificate now
  bool _evaluating = false;
  bool _readEventsEnabled = true;
  bool _writeEventsEnabled = true;
  bool _scheduled = false;

  /// no more records come: the end of the socket, or of TLS
  bool _socketEnded = false;
  bool _socketClosedWrite = false;

  /// the app got the end, or does not want to read
  bool _closedRead = false;

  /// the app writes no more
  bool _closedWrite = false;

  static final Uint8List _none = Uint8List(0);

  /// The bytes of one read of the socket, and the most of [_data]. The data of
  /// some records is never longer than the records.
  static const int _chunk = 64 * 1024;
  static final Uint8List _scratch = Uint8List(_chunk);

  /// Records that TLS did not take yet. While there are some, or [_data], the
  /// socket is not read: a slow app holds one [_chunk] at most.
  Uint8List _records = _none;
  int _recordsAt = 0;

  /// TLS has more data with no new record
  bool _more = false;

  /// what the app did not read yet
  Uint8List _data = _none;
  int _dataAt = 0;

  /// Why there is no more data after [_data]: a bad record, an alert, or a
  /// reset. [_deliver] gives the data first, then this, and an end only when
  /// there is no failure.
  (Object, StackTrace)? _failure;

  /// Records that the socket did not take yet. While there are some, [write]
  /// takes nothing.
  Uint8List _out = _none;
  int _outAt = 0;

  /// a write came in a new handshake (TLS 1.2)
  bool _writeWaits = false;

  String? _selectedProtocol;

  bool get _hasData => _dataAt < _data.length;

  bool get _hasOut => _outAt < _out.length;

  bool get _isPaused => _controller.hasListener && _controller.isPaused;

  // ---- events of the socket ----

  void _onEvent(io.RawSocketEvent event) {
    if (_state == _State.closed) return;
    try {
      switch (event) {
        case io.RawSocketEvent.read:
          if (_evaluating ||
              _hasData ||
              _failure != null ||
              _recordsAt < _records.length) {
            _socket.readEventsEnabled = false;
            return;
          }
          _records = _socket.read(_chunk) ?? _none;
          _recordsAt = 0;
          _advance();
          _deliver();
        case io.RawSocketEvent.write:
          _drain();
        case io.RawSocketEvent.readClosed:
          _socketEnded = true;
          _advance();
          _deliver();
        case io.RawSocketEvent.closed:
          // [_onSocketDone] comes next
          break;
      }
    } on Object catch (error, stack) {
      _fail(error, stack);
    }
  }

  void _onSocketError(Object error, StackTrace stack) {
    // Both sides sent their end, so nothing is lost: the other side was gone
    // when the close_notify came.
    if (_socketEnded && _socketClosedWrite) return _onSocketDone();
    // All of the app is sent, so only its reads need to know of the error.
    if (_socketClosedWrite && _hasData) {
      _failure ??= (error, stack);
      return;
    }
    _fail(error, stack);
  }

  void _onSocketDone() {
    if (_state == _State.closed) return;
    _socketEnded = _socketClosedWrite = true;
    // [_evaluate] goes on with what came
    if (_evaluating) return;
    if (_state == _State.handshake) {
      _fail(
        const io.HandshakeException('Connection terminated during handshake'),
      );
    } else if (!_hasData) {
      _end();
    }
  }

  /// All data is read, and no more comes.
  void _end() {
    if (_failure case (Object error, StackTrace stack)) {
      _fail(error, stack);
    } else {
      _close();
    }
  }

  // ---- in ----

  /// Before the close_notify. When the other side is gone, that one gives a
  /// reset, and the system then drops what waits. So this takes it first: as
  /// much as the buffer of the system has, and the end when it is there.
  void _readBeforeEnd() {
    if (_state != _State.connected || _socketEnded || _failure != null) return;
    io.RawSocket socket = _socket;
    // the records of this one are data there
    if (socket is TlsRawSocket) socket._readBeforeEnd();
    if (_state == _State.closed || _socketEnded) return;
    BytesBuilder records = BytesBuilder(copy: false)
      ..add(Uint8List.sublistView(_records, _recordsAt));
    int left = socket.available();
    while (switch (socket) {
      // one read more than what waits: it finds the end
      NativeRawSocket() => left >= 0,
      // [available] does not count its records
      TlsRawSocket() => true,
      // in dart:io, a read at the end can be an error
      _ => left > 0,
    }) {
      Uint8List? part = socket.read();
      // the read failed
      if (_state == _State.closed) return;
      if (part == null) break;
      records.add(part);
      left -= part.length;
    }
    _records = records.takeBytes();
    _recordsAt = 0;
    // another socket only tells of its end with an event
    _socketEnded = switch (socket) {
      NativeRawSocket(:NativeSocket native) => native.isClosedRead,
      TlsRawSocket() =>
        socket._socketEnded && !socket._hasData && socket._failure == null,
      _ => false,
    };
    _decrypt();
    _schedule();
  }

  /// Goes on with the handshake or the data, as far as the records go.
  void _advance() {
    if (_evaluating) return;
    if (_state == _State.handshake) _handshake();
    if (_state == _State.connected) _decrypt();
  }

  void _handshake() {
    Tls tls = _tls!;
    while (true) {
      int result = tls.handshake(_records, _recordsAt, _records.length);
      _recordsAt += Tls.used;
      // As in dart:io, a client that a server refuses only sees the end: with
      // TLS 1.3 it is connected already, and would get another error.
      if (result == Tls.failed && _host == null) Tls.outClear();
      _flush();
      // a TLS socket below this one can fail in the write
      if (_state == _State.closed) return;
      _logKeys(tls);
      switch (result) {
        case 1:
          _state = _State.connected;
          _selectedProtocol = tls.alpn;
          // no code of the app runs in this call
          Timer.run(_complete);
          return;
        case Tls.wait:
          if (!_socketEnded) return _readSocket();
          throw const io.HandshakeException(
            'Connection terminated during handshake',
          );
        case Tls.ask:
          tls.accept(_onBadCertificate!(tls.certificate!));
        case Tls.evaluate:
          unawaited(_evaluate(tls));
          return;
        default:
          throw io.HandshakeException(
            'Handshake error in ${_host == null ? 'server' : 'client'}',
            io.OSError(tls.failure.message),
          );
      }
    }
  }

  void _complete() {
    if (!_handshakeDone.isCompleted) _handshakeDone.complete(this);
  }

  /// macOS: the system checks the certificate, on another isolate.
  Future<void> _evaluate(Tls tls) async {
    _evaluating = true;
    try {
      int error = await tls.evaluated();
      // it can be closed now
      if (_state != _State.handshake) return;
      bool good =
          error != 0 && (_onBadCertificate?.call(tls.certificate!) ?? false);
      tls.judge(error, good: good);
      _evaluating = false;
      _advance();
      _deliver();
    } on Object catch (error, stack) {
      _fail(error, stack);
    }
  }

  /// Until there is data, or no record is left. An error goes to [_failure].
  void _decrypt() {
    Tls tls = _tls!;
    while (!_hasData && (_more || _recordsAt < _records.length)) {
      int got = tls.read(_records, _recordsAt, _records.length, _scratch);
      _recordsAt += Tls.used;
      _more = Tls.more;
      // a key update, or a new handshake
      _flush();
      if (_state == _State.closed) return;
      if (got > 0) {
        _data = _scratch.sublist(0, got);
        _dataAt = 0;
      } else if (got != Tls.wait) {
        if (got == Tls.closed) {
          _socketEnded = true;
        } else {
          io.OSError failure = tls.failure;
          _failure = (
            io.TlsException('${failure.message} error ${failure.errorCode}'),
            StackTrace.current,
          );
        }
        _records = _none;
        _recordsAt = 0;
        _more = false;
      }
    }
    if (_writeWaits) {
      _writeWaits = false;
      Timer.run(_sendWriteEvent);
    }
    if (_recordsAt == _records.length) {
      _records = _none;
      _recordsAt = 0;
    }
    _readSocket();
  }

  /// Read events of the socket, only while there is room for records.
  void _readSocket() {
    if (_state == _State.closed) return;
    _socket.readEventsEnabled = _state == _State.handshake
        ? !_evaluating
        : _readEventsEnabled && !_hasData && !_closedRead && _failure == null;
  }

  /// Tells the app what there is.
  void _deliver() {
    if (_state != _State.connected) return;
    // also for an app that only writes
    if (_failure != null && !_hasData) return _end();
    if (_closedRead) return;
    if (_hasData) {
      if (!_readEventsEnabled || !_controller.hasListener || _isPaused) return;
      _controller.add(io.RawSocketEvent.read);
      // As in dart:io: the event comes again until all is read.
      _schedule();
    } else if (_socketEnded) {
      _closedRead = true;
      _controller.add(io.RawSocketEvent.readClosed);
      if (_socketClosedWrite) _close();
    }
  }

  void _schedule() {
    if (_scheduled || _state != _State.connected) return;
    if (_failure == null && (_closedRead || !_hasData && !_socketEnded)) return;
    _scheduled = true;
    Timer.run(_onTimer);
  }

  void _onTimer() {
    _scheduled = false;
    _deliver();
  }

  // ---- out ----

  /// Sends the records in [Tls.outData]. What the socket does not take waits in
  /// [_out].
  void _flush() {
    int n = Tls.outLength;
    if (n == 0) return;
    Uint8List records = Tls.outBytes;
    // another TLS below this one uses the same output
    if (_hasOut || _socket is! NativeRawSocket) {
      records = Uint8List.fromList(records);
    }
    Tls.outClear();
    if (_socketClosedWrite) return;
    if (_hasOut) {
      _out =
          (BytesBuilder(copy: false)
                ..add(Uint8List.sublistView(_out, _outAt))
                ..add(records))
              .takeBytes();
      _outAt = 0;
      return;
    }
    int sent = _socket.write(records);
    if (sent == n) return;
    _out = records.sublist(sent);
    _outAt = 0;
    _socket.writeEventsEnabled = true;
  }

  void _drain() {
    if (_hasOut) {
      _outAt += _socket.write(_out, _outAt);
      if (_hasOut) {
        _socket.writeEventsEnabled = true;
        return;
      }
      _out = _none;
      _outAt = 0;
    }
    if (_closedWrite) return _endWrite();
    _sendWriteEvent();
  }

  /// all is sent: the end of our side
  void _endWrite() {
    if (_socketClosedWrite) return;
    _socketClosedWrite = true;
    _socket.shutdown(io.SocketDirection.send);
    if (_closedRead) _end();
  }

  void _sendWriteEvent() {
    if (_closedWrite ||
        !_writeEventsEnabled ||
        _isPaused ||
        _tls == null ||
        _hasOut ||
        _writeWaits) {
      return;
    }
    _writeEventsEnabled = false;
    _controller.add(io.RawSocketEvent.write);
  }

  // ---- the end ----

  void _fail(Object error, [StackTrace? stack]) {
    if (_state == _State.closed) return;
    if (_state == _State.handshake) {
      _handshakeDone.completeError(error, stack);
    } else {
      _controller.addError(error, stack);
    }
    _close();
  }

  void _close() {
    if (_state == _State.closed) return;
    _state = _State.closed;
    _closedWrite = _closedRead = _socketClosedWrite = _socketEnded = true;
    _socket.close().then(_completeClose, onError: _completeClose);
    _tls?.close();
    _tls = null;
    _records = _data = _out = _none;
    _recordsAt = _dataAt = _outAt = 0;
    unawaited(_subscription.cancel());
    unawaited(_controller.close());
  }

  void _completeClose(Object? _) {
    if (!_closeDone.isCompleted) _closeDone.complete(this);
  }

  void _logKeys(Tls tls) {
    void Function(String line)? keyLog = _keyLog;
    if (keyLog == null) return;
    for (String line in const LineSplitter().convert(tls.takeKeyLog())) {
      scheduleMicrotask(() {
        try {
          keyLog('$line\n');
        } on Object catch (_, stack) {
          // as in dart:io: there is no other place for it
          io.stderr
            ..writeln('Failure in keyLog callback:')
            ..writeln(stack);
        }
      });
    }
  }

  // ---- RawSocket ----

  @override
  StreamSubscription<io.RawSocketEvent> listen(
    void Function(io.RawSocketEvent event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    _sendWriteEvent();
    return _controller.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  void _onPauseChange() {
    if (_state == _State.closed) return;
    if (_controller.isPaused) {
      _subscription.pause();
    } else {
      _schedule();
      _sendWriteEvent();
      if (_state != _State.closed) _subscription.resume();
    }
  }

  @override
  int available() => _data.length - _dataAt;

  @override
  Uint8List? read([int? len]) {
    if (len != null && len < 0) {
      throw ArgumentError(
        'Invalid length parameter in SecureSocket.read (length: $len)',
      );
    }
    if (_closedRead) {
      throw const io.SocketException('Reading from a closed socket');
    }
    int left = available();
    if (left == 0 || len == 0) return null;
    Uint8List result;
    if (len == null || len >= left) {
      result = _dataAt == 0 ? _data : _data.sublist(_dataAt);
      _data = _none;
      _dataAt = 0;
      _decrypt();
    } else {
      result = _data.sublist(_dataAt, _dataAt + len);
      _dataAt += len;
    }
    _schedule();
    return result;
  }

  @override
  int write(List<int> buffer, [int offset = 0, int? count]) {
    if (count != null && count < 0) {
      throw ArgumentError(
        'Invalid bytes parameter in SecureSocket.read (bytes: $count)',
      );
    }
    if (offset < 0) {
      throw ArgumentError(
        'Invalid offset parameter in SecureSocket.read (offset: $offset)',
      );
    }
    if (_closedWrite) {
      if (!_controller.isClosed) {
        _controller.addError(
          const io.SocketException('Writing to a closed socket'),
        );
      }
      return 0;
    }
    int end = offset + NativeSocket.checkRange(buffer, offset, count);
    int at = offset;
    // a part at a time: a full socket stops the encrypting early
    while (at < end && !_hasOut && !_writeWaits) {
      int next = at + _chunk < end ? at + _chunk : end;
      Uint8List part = buffer is Uint8List
          ? Uint8List.sublistView(buffer, at, next)
          : Uint8List.fromList(buffer.sublist(at, next));
      int taken = _tls!.tryWrite(part);
      if (taken == Tls.wait) {
        _writeWaits = true;
      } else if (taken < 0) {
        io.OSError failure = _tls!.failure;
        _fail(
          io.TlsException('${failure.message} error ${failure.errorCode}'),
          StackTrace.current,
        );
        break;
      } else {
        at = next;
        _flush();
      }
    }
    return at - offset;
  }

  @override
  Future<RawSecureSocket> close() {
    shutdown(io.SocketDirection.both);
    return _closeDone.future;
  }

  @override
  void shutdown(io.SocketDirection direction) {
    if (_state == _State.closed) return;
    bool both = direction == io.SocketDirection.both;
    if ((both || direction == io.SocketDirection.send) && !_closedWrite) {
      if (!both && !_closedRead) {
        _readBeforeEnd();
        if (_state == _State.closed) return;
      }
      _closedWrite = true;
      // the other side then knows that it has all
      _tls!.shutdown();
      _flush();
      if (!_hasOut) _endWrite();
    }
    if (both || direction == io.SocketDirection.receive) {
      _closedRead = true;
      _socketEnded = true;
      _data = _records = _none;
      _dataAt = _recordsAt = 0;
      // the app wants to know no more
      if (both) _failure = null;
      if (_socketClosedWrite) {
        _end();
      } else {
        _socket.shutdown(io.SocketDirection.receive);
        _schedule();
      }
    }
  }

  @override
  bool get readEventsEnabled => _readEventsEnabled;

  @override
  set readEventsEnabled(bool value) {
    _readEventsEnabled = value;
    _readSocket();
    _schedule();
  }

  @override
  bool get writeEventsEnabled => _writeEventsEnabled;

  @override
  set writeEventsEnabled(bool value) {
    _writeEventsEnabled = value;
    if (value) Timer.run(_sendWriteEvent);
  }

  @override
  SocketMessage? readMessage([int? count]) =>
      throw UnsupportedError('Message-passing not supported by secure sockets');

  @override
  int sendMessage(
    List<io.SocketControlMessage> controlMessages,
    List<int> data, [
    int offset = 0,
    int? count,
  ]) =>
      throw UnsupportedError('Message-passing not supported by secure sockets');

  @override
  int get port => _socket.port;

  @override
  int get remotePort => _socket.remotePort;

  @override
  io.InternetAddress get address => _socket.address;

  @override
  io.InternetAddress get remoteAddress => _socket.remoteAddress;

  @override
  bool setOption(io.SocketOption option, bool enabled) =>
      _socket.setOption(option, enabled);

  @override
  Uint8List getRawOption(io.RawSocketOption option) =>
      _socket.getRawOption(option);

  @override
  void setRawOption(io.RawSocketOption option) => _socket.setRawOption(option);

  // ---- RawSecureSocket ----

  /// null too when this socket is closed
  @override
  io.X509Certificate? get peerCertificate => _tls?.certificate;

  @override
  String? get selectedProtocol => _selectedProtocol;

  /// As in `dart:io`, no new handshake starts.
  @override
  @Deprecated('Not implemented')
  void renegotiate({
    bool useSessionCache = true,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
  }) {
    if (_state != _State.connected) {
      throw const io.HandshakeException(
        'Called renegotiate on a non-connected socket',
      );
    }
  }
}
