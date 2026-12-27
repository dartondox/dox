import 'dart:io' as io;
import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/src/address.dart';
import 'package:dox_io/src/native_socket.dart';
import 'package:dox_io/src/raw_socket.dart';
import 'package:dox_io/src/socket.dart';

/// The `ResourceHandle` of `dart:io`, which also takes and gives the sockets of
/// this package. At run time it is one of `dart:io`.
extension type ResourceHandle._(io.ResourceHandle _handle)
    implements io.ResourceHandle {
  ResourceHandle.fromFile(io.RandomAccessFile file)
    : this._(io.ResourceHandle.fromFile(file));

  factory ResourceHandle.fromSocket(io.Socket socket) {
    if (socket is! NativeStreamSocket) {
      return ResourceHandle._(io.ResourceHandle.fromSocket(socket));
    }
    NativeRawSocket? raw = socket.raw;
    if (raw == null) throw ArgumentError('Socket is closed');
    return ResourceHandle.fromRawSocket(raw);
  }

  factory ResourceHandle.fromRawSocket(io.RawSocket socket) {
    if (socket is! NativeRawSocket) {
      return ResourceHandle._(io.ResourceHandle.fromRawSocket(socket));
    }
    socket.native.duplicated = true;
    return SocketControlMessage.fromFiles(
      Uint8List.sublistView(Int32List(1)..[0] = socket.native.fd),
    ).extractHandles().first;
  }

  ResourceHandle.fromRawDatagramSocket(io.RawDatagramSocket socket)
    : this._(io.ResourceHandle.fromRawDatagramSocket(socket));

  ResourceHandle.fromStdin(io.Stdin stdin)
    : this._(io.ResourceHandle.fromStdin(stdin));

  ResourceHandle.fromStdout(io.Stdout stdout)
    : this._(io.ResourceHandle.fromStdout(stdout));

  ResourceHandle.fromReadPipe(io.ReadPipe pipe)
    : this._(io.ResourceHandle.fromReadPipe(pipe));

  ResourceHandle.fromWritePipe(io.WritePipe pipe)
    : this._(io.ResourceHandle.fromWritePipe(pipe));

  /// `dart:io` has it on no OS.
  Socket toSocket() =>
      NativeStreamSocket.ofRaw(toRawSocket() as NativeRawSocket);

  RawSocket toRawSocket() {
    try {
      // dart:io has it on no OS: it only marks the handle as used, or throws
      // a StateError because it is
      _handle.toSocket();
      // ignore: avoid_catching_errors
    } on TypeError {
      // its answer is no socket
    }
    int fd = io.SocketControlMessage.fromHandles(<io.ResourceHandle>[_handle])
        .data
        .buffer
        .asInt32List()
        .first;
    Uint8List? name = c.localName(fd);
    if (name == null) throw const io.OSError('Failed to get socket address');
    return NativeRawSocket(NativeSocket.of(fd, SocketAddress.decode(name)));
  }
}

/// The `SocketControlMessage` of `dart:io`, with a [ResourceHandle] of this
/// package. At run time it is one of `dart:io`.
extension type SocketControlMessage._(io.SocketControlMessage _message)
    implements io.SocketControlMessage {
  SocketControlMessage.fromHandles(List<io.ResourceHandle> handles)
    : this._(io.SocketControlMessage.fromHandles(handles));

  /// [files] has the descriptors, 4 bytes each. `dart:io` makes a message only
  /// from handles: it gets one for each place, then the bytes go in.
  factory SocketControlMessage.fromFiles(Uint8List files) {
    io.SocketControlMessage message = io.SocketControlMessage.fromHandles(
      List<io.ResourceHandle>.filled(
        files.length ~/ 4,
        io.ResourceHandle.fromStdout(io.stdout),
      ),
    );
    message.data.setAll(0, files);
    return SocketControlMessage._(message);
  }

  /// the descriptors in [data]
  Int32List get files => _message.data.buffer.asInt32List();

  // the same type at run time
  List<ResourceHandle> extractHandles() =>
      _message.extractHandles() as List<ResourceHandle>;
}

/// The `SocketMessage` of `dart:io`, with a [SocketControlMessage] of this
/// package. At run time it is one of `dart:io`.
extension type SocketMessage._(io.SocketMessage _message)
    implements io.SocketMessage {
  SocketMessage(Uint8List data, List<io.SocketControlMessage> controlMessages)
    : this._(io.SocketMessage(data, controlMessages));

  // the same type at run time
  List<SocketControlMessage> get controlMessages =>
      _message.controlMessages as List<SocketControlMessage>;
}
