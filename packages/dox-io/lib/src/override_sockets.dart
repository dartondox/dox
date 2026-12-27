import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:dox_io/src/socket.dart';

/// A `Socket` of `dart:io` that an `IOOverrides` gave, as the [Socket] of this
/// package.
base class OverrideSocket extends StreamView<Uint8List> implements Socket {
  OverrideSocket(this._socket) : super(_socket);

  static Socket of(io.Socket socket) =>
      socket is Socket ? socket : OverrideSocket(socket);

  /// The reverse of [of].
  static io.Socket unwrap(io.Socket socket) =>
      socket is OverrideSocket ? socket._socket : socket;

  final io.Socket _socket;

  @override
  Encoding get encoding => _socket.encoding;

  @override
  set encoding(Encoding value) => _socket.encoding = value;

  @override
  void write(Object? object) => _socket.write(object);

  @override
  void writeln([Object? object = '']) => _socket.writeln(object);

  @override
  void writeCharCode(int charCode) => _socket.writeCharCode(charCode);

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) =>
      _socket.writeAll(objects, separator);

  @override
  void add(List<int> data) => _socket.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _socket.addError(error, stackTrace);

  @override
  Future<dynamic> addStream(Stream<List<int>> stream) =>
      _socket.addStream(stream);

  @override
  Future<dynamic> flush() => _socket.flush();

  @override
  Future<dynamic> close() => _socket.close();

  @override
  Future<dynamic> get done => _socket.done;

  @override
  void destroy() => _socket.destroy();

  @override
  bool setOption(io.SocketOption option, bool enabled) =>
      _socket.setOption(option, enabled);

  @override
  Uint8List getRawOption(io.RawSocketOption option) =>
      _socket.getRawOption(option);

  @override
  void setRawOption(io.RawSocketOption option) => _socket.setRawOption(option);

  @override
  int get port => _socket.port;

  @override
  io.InternetAddress get address => _socket.address;

  @override
  int get remotePort => _socket.remotePort;

  @override
  io.InternetAddress get remoteAddress => _socket.remoteAddress;
}

/// A `ServerSocket` of `dart:io` that an `IOOverrides` gave, as the
/// [ServerSocket] of this package.
final class OverrideServerSocket extends StreamView<Socket>
    implements ServerSocket {
  OverrideServerSocket(this._server) : super(_server.map(OverrideSocket.of));

  final io.ServerSocket _server;

  @override
  int get port => _server.port;

  @override
  io.InternetAddress get address => _server.address;

  @override
  Future<ServerSocket> close() => _server.close().then(_self);

  ServerSocket _self(void _) => this;
}
