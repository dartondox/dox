// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.
//
// It follows `_Socket`, `_SocketStreamConsumer` and `_ServerSocket` in the Dart
// SDK (sdk/lib/_internal/vm/bin/socket_patch.dart), see LICENSE.

import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:dox_io/src/dialer.dart';
import 'package:dox_io/src/native_socket.dart';
import 'package:dox_io/src/override_sockets.dart';
import 'package:dox_io/src/raw_socket.dart';

/// The `Socket` of `dart:io`, on the sockets of this package.
///
/// It is also a `Socket` of `dart:io`: you can give it to code that asks for
/// one. Only `SecureSocket.secure` and `SecureSocket.secureServer` of `dart:io`
/// can not take it (those of this package can): they use a private method of
/// the `dart:io` socket.
abstract interface class Socket implements io.Socket {
  /// See `Socket.connect` of `dart:io`.
  static Future<Socket> connect(
    dynamic host,
    int port, {
    dynamic sourceAddress,
    int sourcePort = 0,
    Duration? timeout,
  }) {
    io.IOOverrides? overrides = io.IOOverrides.current;
    if (overrides != null) {
      return overrides
          .socketConnect(
            host,
            port,
            sourceAddress: sourceAddress,
            sourcePort: sourcePort,
            timeout: timeout,
          )
          .then(OverrideSocket.of);
    }
    return Dialer.connect(
      host,
      port,
      sourceAddress,
      sourcePort,
      timeout,
    ).then(NativeStreamSocket.new);
  }

  /// See `Socket.startConnect` of `dart:io`.
  static Future<io.ConnectionTask<Socket>> startConnect(
    dynamic host,
    int port, {
    dynamic sourceAddress,
    int sourcePort = 0,
  }) {
    io.IOOverrides? overrides = io.IOOverrides.current;
    if (overrides != null) {
      return overrides
          .socketStartConnect(
            host,
            port,
            sourceAddress: sourceAddress,
            sourcePort: sourcePort,
          )
          .then(_overrideTask);
    }
    return Dialer.start(host, port, sourceAddress, sourcePort).then(_task);
  }

  static io.ConnectionTask<Socket> _task(Dialer dialer) =>
      io.ConnectionTask.fromSocket<Socket>(
        dialer.socket.then(NativeStreamSocket.new),
        dialer.cancel,
      );

  static io.ConnectionTask<Socket> _overrideTask(
    io.ConnectionTask<io.Socket> task,
  ) => io.ConnectionTask.fromSocket<Socket>(
    task.socket.then(OverrideSocket.of),
    task.cancel,
  );
}

/// The `ServerSocket` of `dart:io`, on the sockets of this package.
///
/// It gives the [Socket] of this package, so it can not also be a
/// `ServerSocket` of `dart:io`: `HttpServer.listenOn` does not take it.
abstract interface class ServerSocket implements Stream<Socket> {
  /// See `ServerSocket.bind` of `dart:io`.
  static Future<ServerSocket> bind(
    dynamic address,
    int port, {
    int backlog = 0,
    bool v6Only = false,
    bool shared = false,
  }) {
    io.IOOverrides? overrides = io.IOOverrides.current;
    if (overrides != null) {
      return overrides
          .serverSocketBind(
            address,
            port,
            backlog: backlog,
            v6Only: v6Only,
            shared: shared,
          )
          .then(OverrideServerSocket.new);
    }
    return RawServerSocket.bind(
      address,
      port,
      backlog: backlog,
      v6Only: v6Only,
      shared: shared,
    ).then(_NativeServerSocket.new);
  }

  /// The port used by this socket.
  int get port;

  /// The address used by this socket.
  io.InternetAddress get address;

  /// Closes the socket. The future completes when it is closed.
  Future<ServerSocket> close();
}

final class _NativeServerSocket extends Stream<Socket> implements ServerSocket {
  _NativeServerSocket(this._raw);

  final RawServerSocket _raw;

  @override
  StreamSubscription<Socket> listen(
    void Function(Socket event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _raw
      .map<Socket>(_wrap)
      .listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

  static Socket _wrap(RawSocket raw) =>
      NativeStreamSocket.ofRaw(raw as NativeRawSocket);

  @override
  int get port => _raw.port;

  @override
  io.InternetAddress get address => _raw.address;

  @override
  Future<ServerSocket> close() => _raw.close().then(_self);

  ServerSocket _self(void _) => this;
}

/// Writes the streams that go to a socket.
final class _SocketConsumer implements StreamConsumer<List<int>> {
  _SocketConsumer(this._socket);

  final StreamSocket<RawSocket> _socket;
  StreamSubscription<List<int>>? _subscription;
  Completer<Socket>? _completer;

  /// the bytes that the OS did not take whole yet
  List<int>? _buffer;
  int _offset = 0;
  bool _paused = false;

  @override
  Future<Socket> addStream(Stream<List<int>> stream) {
    _socket._listenToRaw();
    Completer<Socket> completer = _completer = Completer<Socket>();
    if (_socket.raw == null) {
      done();
    } else {
      _subscription = stream.listen(
        _add,
        onError: _failed,
        onDone: done,
        cancelOnError: true,
      );
    }
    return completer.future;
  }

  void _add(List<int> data) {
    _buffer = data;
    _offset = 0;
    try {
      write();
    } on Object catch (error) {
      _buffer = null;
      _socket.destroy();
      stop();
      done(error);
    }
  }

  void _failed(Object error, StackTrace stack) {
    _socket.destroy();
    done(error, stack);
  }

  @override
  Future<Socket> close() {
    _socket._consumerDone();
    return Future<Socket>.value(_socket);
  }

  void write() {
    StreamSubscription<List<int>>? subscription = _subscription;
    List<int>? buffer = _buffer;
    if (subscription == null || buffer == null) return;
    int left = buffer.length - _offset;
    if (left > 0) {
      int sent = _socket.raw?.write(buffer, _offset, left) ?? 0;
      _offset += sent;
      if (sent < left) {
        if (!_paused) {
          _paused = true;
          subscription.pause();
        }
        _socket.raw?.writeEventsEnabled = true;
        return;
      }
    }
    _buffer = null;
    if (_paused) {
      _paused = false;
      subscription.resume();
    }
  }

  void done([Object? error, StackTrace? stack]) {
    Completer<Socket>? completer = _completer;
    if (completer == null) return;
    _completer = null;
    if (error != null) {
      completer.completeError(error, stack);
    } else {
      completer.complete(_socket);
    }
  }

  void stop() {
    StreamSubscription<List<int>>? subscription = _subscription;
    if (subscription == null) return;
    unawaited(subscription.cancel());
    _subscription = null;
    _paused = false;
    _socket.raw?.writeEventsEnabled = false;
  }
}

/// A plain socket.
final class NativeStreamSocket extends StreamSocket<NativeRawSocket> {
  NativeStreamSocket(NativeSocket native) : this.ofRaw(NativeRawSocket(native));

  NativeStreamSocket.ofRaw(super.raw);
}

/// A [Socket] on top of a [RawSocket].
abstract base class StreamSocket<R extends RawSocket> extends Stream<Uint8List>
    implements Socket {
  StreamSocket(R raw) : _raw = raw {
    _controller
      ..onListen = _onListenChange
      ..onCancel = _onListenChange
      ..onPause = _onPauseChange
      ..onResume = _onPauseChange;
    // Off until something listens, or a write has to wait.
    raw
      ..readEventsEnabled = false
      ..writeEventsEnabled = false;
  }

  R? _raw;

  /// null when this socket was destroyed
  R? get raw => _raw;

  final StreamController<Uint8List> _controller = StreamController<Uint8List>(
    sync: true,
  );
  bool _controllerClosed = false;
  late final _SocketConsumer _consumer = _SocketConsumer(this);
  late final io.IOSink _sink = io.IOSink(_consumer);
  StreamSubscription<io.RawSocketEvent>? _subscription;
  Completer<void>? _detaching;

  /// Gives the raw socket and its subscription away, for TLS. What was added
  /// goes out first. This socket is closed then.
  Future<(R, StreamSubscription<io.RawSocketEvent>?)> detach() async {
    Completer<void> written = _detaching = Completer<void>();
    unawaited(_sink.close());
    await written.future;
    R raw = _open;
    _raw = null;
    return (raw, _subscription);
  }

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _controller.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  Encoding get encoding => _sink.encoding;

  @override
  set encoding(Encoding value) => _sink.encoding = value;

  @override
  void write(Object? object) => _sink.write(object);

  @override
  void writeln([Object? object = '']) => _sink.writeln(object);

  @override
  void writeCharCode(int charCode) => _sink.writeCharCode(charCode);

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) =>
      _sink.writeAll(objects, separator);

  @override
  void add(List<int> data) => _sink.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      throw UnsupportedError('Cannot send errors on sockets');

  @override
  Future<dynamic> addStream(Stream<List<int>> stream) =>
      _sink.addStream(stream);

  @override
  Future<dynamic> flush() => _sink.flush();

  @override
  Future<dynamic> close() => _sink.close();

  @override
  Future<dynamic> get done => _sink.done;

  @override
  void destroy() {
    R? raw = _raw;
    if (raw == null) return;
    _consumer.stop();
    _raw = null;
    unawaited(raw.close());
    _controllerClosed = true;
    unawaited(_controller.close());
  }

  R get _open => _raw ?? (throw const io.SocketException.closed());

  @override
  bool setOption(io.SocketOption option, bool enabled) =>
      _open.setOption(option, enabled);

  @override
  Uint8List getRawOption(io.RawSocketOption option) =>
      _open.getRawOption(option);

  @override
  void setRawOption(io.RawSocketOption option) => _open.setRawOption(option);

  @override
  int get port => _open.port;

  @override
  io.InternetAddress get address => _open.address;

  @override
  int get remotePort => _open.remotePort;

  @override
  io.InternetAddress get remoteAddress => _open.remoteAddress;

  /// The stream and the writes both need the events of the raw socket: they
  /// share its errors and its end.
  void _listenToRaw() {
    _subscription ??= _raw?.listen(
      _onEvent,
      onError: _onError,
      onDone: _onDone,
      cancelOnError: true,
    );
  }

  void _onListenChange() {
    if (_controller.hasListener) {
      _listenToRaw();
      _raw?.readEventsEnabled = true;
    } else {
      _controllerClosed = true;
      _raw?.shutdown(io.SocketDirection.receive);
    }
  }

  void _onPauseChange() => _raw?.readEventsEnabled = !_controller.isPaused;

  void _onEvent(io.RawSocketEvent event) {
    switch (event) {
      case io.RawSocketEvent.read:
        Uint8List? data = _raw?.read();
        if (data != null) _controller.add(data);
      case io.RawSocketEvent.write:
        _consumer.write();
      case io.RawSocketEvent.readClosed:
        _controllerClosed = true;
        unawaited(_controller.close());
      case io.RawSocketEvent.closed:
        // [_onDone] comes next
        break;
    }
  }

  void _onDone() {
    if (!_controllerClosed) {
      _controllerClosed = true;
      unawaited(_controller.close());
    }
    _consumer.done();
  }

  void _onError(Object error, StackTrace stack) {
    if (!_controllerClosed) {
      _controllerClosed = true;
      _controller.addError(error, stack);
      unawaited(_controller.close());
    }
    _consumer.done(error, stack);
  }

  void _consumerDone() {
    Completer<void>? detaching = _detaching;
    if (detaching != null) return detaching.complete();
    R? raw = _raw;
    if (raw == null) return;
    raw
      ..shutdown(io.SocketDirection.send)
      ..writeEventsEnabled = false;
  }
}
