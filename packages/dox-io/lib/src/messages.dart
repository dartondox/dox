import 'dart:ffi';
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/src/handles.dart';
import 'package:dox_io/src/native_socket.dart';
import 'package:ffi/ffi.dart';

/// `sendmsg` and `recvmsg` (Linux and macOS): bytes with control messages, eg.
/// open files for another process.
abstract final class ControlMessages {
  /// the control bytes that one read can get, as in dart:io
  static const int _maxControl = 2048;

  // `struct cmsghdr`: the length (8 bytes on Linux, 4 on macOS), the level, the
  // type and the data. The next one starts at a multiple of [_align].
  static final int _header = c.isMac ? 12 : 16;
  static final int _align = c.isMac ? 4 : 8;

  static int _padded(int length) => (length + _align - 1) & -_align;

  static void _checkPlatform() {
    if (c.isWindows) {
      throw UnsupportedError('This is not supported on this operating system');
    }
  }

  /// `struct msghdr` with one iovec: [size] bytes at [data], and [space] bytes
  /// at [control].
  static Pointer<Uint8> _message(
    Arena arena,
    Pointer<Uint8> data,
    int size,
    Pointer<Uint8> control,
    int space,
  ) {
    Pointer<Int64> part = arena<Int64>(2);
    part[0] = data.address;
    part[1] = size;
    Pointer<Uint8> message = arena<Uint8>(56);
    Pointer<Int64> words = message.cast();
    words[2] = part.address;
    words[3] = 1;
    words[4] = control.address;
    // macOS: 4 bytes, then the flags (0)
    words[5] = space;
    return message;
  }

  /// See `RawSocket.sendMessage`.
  static int send(
    NativeSocket socket,
    List<io.SocketControlMessage> messages,
    List<int> data,
    int offset,
    int? count,
  ) {
    _checkPlatform();
    int size = NativeSocket.checkRange(data, offset, count);
    if (socket.isClosing) return 0;
    return using((Arena arena) {
      Pointer<Uint8> bytes = arena<Uint8>(size + 1);
      bytes.asTypedList(size).setRange(0, size, data, offset);
      int space = 0;
      for (io.SocketControlMessage message in messages) {
        space += _padded(_header + message.data.length);
      }
      Pointer<Uint8> control = space == 0 ? nullptr : arena<Uint8>(space);
      Uint8List view = control.asTypedList(space);
      ByteData fields = ByteData.sublistView(view);
      int at = 0;
      for (io.SocketControlMessage message in messages) {
        int length = _header + message.data.length;
        fields
          ..setUint32(at, length, Endian.host)
          ..setInt32(at + _header - 8, message.level, Endian.host)
          ..setInt32(at + _header - 4, message.type, Endian.host);
        view.setAll(at + _header, message.data);
        at += _padded(length);
      }
      return socket.sent(
        c.sendMessage(socket.fd, _message(arena, bytes, size, control, space)),
        size,
        'SendMessage failed',
      );
    });
  }

  /// See `RawSocket.readMessage`.
  static SocketMessage? receive(NativeSocket socket, int? count) {
    _checkPlatform();
    if (count != null && count <= 0) {
      throw ArgumentError('Illegal length $count');
    }
    if (socket.isClosing) return null;
    return using((Arena arena) {
      int size = count ?? socket.available;
      Pointer<Uint8> bytes = arena<Uint8>(size + 1);
      Pointer<Uint8> control = arena<Uint8>(_maxControl);
      Pointer<Uint8> message = _message(
        arena,
        bytes,
        size,
        control,
        _maxControl,
      );
      int got = c.receiveMessage(socket.fd, message);
      if (!socket.received(got, size)) return null;
      // a call that failed gave no files, whatever is in the buffer
      int space = got < 0
          ? 0
          : c.isMac
          ? (message + 40).cast<Uint32>().value
          : (message + 40).cast<Uint64>().value;
      return SocketMessage(
        Uint8List.fromList(bytes.asTypedList(got < 0 ? 0 : got)),
        _parse(control.asTypedList(space)),
      );
    });
  }

  static List<SocketControlMessage> _parse(Uint8List control) {
    List<SocketControlMessage> messages = <SocketControlMessage>[];
    ByteData fields = ByteData.sublistView(control);
    int at = 0;
    while (at + _header <= control.length) {
      int length = fields.getUint32(at, Endian.host);
      if (length < _header || at + length > control.length) break;
      SocketControlMessage message = SocketControlMessage.fromFiles(
        control.sublist(at + _header, at + length),
      );
      if (c.isMac) message.files.forEach(c.closeOnExec);
      messages.add(message);
      at += _padded(length);
    }
    return messages;
  }
}
