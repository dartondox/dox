// Copyright (c) 2013, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.
//
// It follows `_RawSocket` and `_RawServerSocket` in the Dart SDK
// (sdk/lib/_internal/vm/bin/socket_patch.dart), see LICENSE.

import 'dart:async';
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/src/dialer.dart';
import 'package:dox_io/src/handles.dart';
import 'package:dox_io/src/messages.dart';
import 'package:dox_io/src/native_socket.dart';
import 'package:dox_io/waker.dart';

/// The `RawSocket` of `dart:io`, on the sockets of this package.
///
/// It is also a `RawSocket` of `dart:io`: you can give it to code that asks
/// for one.
abstract interface class RawSocket implements io.RawSocket {
  /// See `RawSocket.connect` of `dart:io`.
  static Future<RawSocket> connect(
    dynamic host,
    int port, {
    dynamic sourceAddress,
    int sourcePort = 0,
    Duration? timeout,
  }) => Dialer.connect(
    host,
    port,
    sourceAddress,
    sourcePort,
    timeout,
  ).then(NativeRawSocket.new);

  /// See `RawSocket.startConnect` of `dart:io`.
  static Future<RawConnectionTask> startConnect(
    dynamic host,
    int port, {
    dynamic sourceAddress,
    int sourcePort = 0,
  }) => Dialer.start(
    host,
    port,
    sourceAddress,
    sourcePort,
  ).then(RawConnectionTask._);

  @override
  SocketMessage? readMessage([int? count]);

  @override
  Future<RawSocket> close();
}

/// A connect of a [RawSocket] that you can stop.
///
/// It has the members of a `ConnectionTask<RawSocket>` of `dart:io`, but it is
/// not one: only `dart:io` can make a `ConnectionTask` for a raw socket.
final class RawConnectionTask {
  RawConnectionTask._(Dialer dialer)
    : _dialer = dialer,
      socket = dialer.socket.then(NativeRawSocket.new);

  final Dialer _dialer;

  /// The connected socket. After [cancel], a `SocketException`.
  final Future<RawSocket> socket;

  /// Stops the connect.
  void cancel() => _dialer.cancel();
}

/// The `RawServerSocket` of `dart:io`, on the sockets of this package.
abstract interface class RawServerSocket implements Stream<RawSocket> {
  /// See `RawServerSocket.bind` of `dart:io`.
  static Future<RawServerSocket> bind(
    dynamic address,
    int port, {
    int backlog = 0,
    bool v6Only = false,
    bool shared = false,
  }) {
    Dialer.checkPort(port);
    if (backlog < 0) throw ArgumentError('Invalid backlog $backlog');
    return NativeRawServerSocket.open(address, port, backlog, v6Only, shared);
  }

  /// The port used by this socket.
  int get port;

  /// The address used by this socket.
  io.InternetAddress get address;

  /// Closes the socket. The future completes when it is closed.
  Future<RawServerSocket> close();
}

final class NativeRawSocket extends Stream<io.RawSocketEvent>
    implements RawSocket, SocketEvents {
  NativeRawSocket(this.native) {
    _controller
      ..onListen = _resume
      ..onCancel = close
      ..onPause = _pause
      ..onResume = _resume;
    native.events = this;
  }

  final NativeSocket native;
  final Zone _zone = Zone.current;
  final StreamController<io.RawSocketEvent> _controller =
      StreamController<io.RawSocketEvent>(sync: true);
  bool _readEventsEnabled = true;
  bool _writeEventsEnabled = true;

  @override
  void onRead() => _controller.add(io.RawSocketEvent.read);

  @override
  void onWrite() {
    // one event for each time that it is set to true
    _writeEventsEnabled = false;
    _controller.add(io.RawSocketEvent.write);
  }

  @override
  void onReadClosed() => _controller.add(io.RawSocketEvent.readClosed);

  @override
  void onError(Object error, StackTrace? stack) =>
      _zone.runBinaryGuarded(_controller.addError, error, stack);

  @override
  void onDestroyed() {
    _controller.add(io.RawSocketEvent.closed);
    unawaited(_controller.close());
  }

  @override
  StreamSubscription<io.RawSocketEvent> listen(
    void Function(io.RawSocketEvent event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _controller.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  void _pause() => native.setListening(read: false, write: false);

  void _resume() =>
      native.setListening(read: _readEventsEnabled, write: _writeEventsEnabled);

  @override
  bool get readEventsEnabled => _readEventsEnabled;

  @override
  set readEventsEnabled(bool value) {
    if (value == _readEventsEnabled) return;
    _readEventsEnabled = value;
    if (!_controller.isPaused) _resume();
  }

  @override
  bool get writeEventsEnabled => _writeEventsEnabled;

  @override
  set writeEventsEnabled(bool value) {
    if (value == _writeEventsEnabled) return;
    _writeEventsEnabled = value;
    if (!_controller.isPaused) _resume();
  }

  @override
  int available() => native.available;

  @override
  Uint8List? read([int? len]) => native.read(len);

  @override
  SocketMessage? readMessage([int? count]) =>
      ControlMessages.receive(native, count);

  @override
  int write(List<int> buffer, [int offset = 0, int? count]) =>
      native.write(buffer, offset, count);

  @override
  int sendMessage(
    List<io.SocketControlMessage> controlMessages,
    List<int> data, [
    int offset = 0,
    int? count,
  ]) => ControlMessages.send(native, controlMessages, data, offset, count);

  @override
  Future<RawSocket> close() => native.close().then(_self);

  RawSocket _self(void _) => this;

  @override
  void shutdown(io.SocketDirection direction) => native.shutdown(direction);

  @override
  int get port => native.port;

  @override
  int get remotePort => native.remotePort;

  @override
  io.InternetAddress get address => native.address;

  @override
  io.InternetAddress get remoteAddress => native.remoteAddress;

  /// The only public option of [io.SocketOption] is `tcpNoDelay`.
  @override
  bool setOption(io.SocketOption option, bool enabled) {
    native.setOption(
      c.ipprotoTcp,
      c.tcpNoDelay,
      Uint8List(4)..[0] = enabled ? 1 : 0,
    );
    return true;
  }

  @override
  Uint8List getRawOption(io.RawSocketOption option) {
    native.getOption(option.level, option.option, option.value);
    return option.value;
  }

  @override
  void setRawOption(io.RawSocketOption option) =>
      native.setOption(option.level, option.option, option.value);
}

final class NativeRawServerSocket extends Stream<RawSocket>
    implements RawServerSocket, SocketEvents {
  NativeRawServerSocket._(this._native) {
    _native.events = this;
  }

  static Future<NativeRawServerSocket> open(
    Object? address,
    int port,
    int backlog,
    bool v6Only,
    bool shared,
  ) async {
    if (address is String) address = Dialer.unescape(address);
    io.InternetAddress ip = address is io.InternetAddress
        ? address
        : (await io.InternetAddress.lookup(address as String)).first;
    if (ip.type == io.InternetAddressType.unix &&
        io.FileSystemEntity.isLinkSync(ip.address)) {
      ip = io.InternetAddress(
        io.Link(ip.address).targetSync(),
        type: io.InternetAddressType.unix,
      );
    }
    // A kill in a shared bind leaves the lock of [locked] behind. The helper
    // gives it back, so it must run before.
    if (shared) await Waker.hold();
    try {
      return NativeRawServerSocket._(
        NativeSocket.listen(ip, port, backlog, v6Only, shared),
      );
    } on io.OSError catch (error) {
      throw io.SocketException(
        'Failed to create server socket',
        osError: error,
        address: ip,
        port: port,
      );
    } finally {
      if (shared) Waker.release();
    }
  }

  final NativeSocket _native;
  StreamController<RawSocket>? _controller;
  late Zone _zone;

  /// The most clients of one read event. The others wait for the next turn, so
  /// a wave of clients does not stop the rest of the app.
  static const int _batch = 64;

  @override
  StreamSubscription<RawSocket> listen(
    void Function(RawSocket event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    if (_controller != null) {
      throw StateError('Stream was already listened to');
    }
    _zone = Zone.current;
    StreamController<RawSocket> controller = _controller =
        StreamController<RawSocket>(
          sync: true,
          onListen: _resume,
          onCancel: close,
          onPause: _pause,
          onResume: _resume,
        );
    return controller.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  void _pause() => _native.setListening(read: false, write: false);

  void _resume() => _native.setListening(read: true, write: false);

  @override
  void onRead() => _zone.runGuarded(_accept);

  void _accept() {
    StreamController<RawSocket> controller = _controller!;
    // one for each turn when other isolates take clients too
    int left = _native.isShared ? 1 : _batch;
    while (left-- > 0 && !controller.isPaused) {
      NativeSocket? client = _native.accept();
      if (client == null) return;
      controller.add(NativeRawSocket(client));
    }
  }

  @override
  void onError(Object error, StackTrace? stack) {
    _zone.runBinaryGuarded(_controller!.addError, error, stack);
    unawaited(_controller!.close());
  }

  @override
  void onDestroyed() => unawaited(_controller?.close());

  @override
  void onWrite() {}

  @override
  void onReadClosed() {}

  @override
  int get port => _native.port;

  @override
  io.InternetAddress get address => _native.address;

  @override
  Future<RawServerSocket> close() => _native.close().then(_self);

  RawServerSocket _self(void _) => this;
}
