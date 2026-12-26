import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;

/// Turns an [InternetAddress] and a port into the `struct sockaddr` of the OS,
/// and back.
///
/// ```dart
/// // also a Unix socket, and an address with a scope (fe80::1%eth0)
/// int fd = c.streamSocket(c.SocketAddress.familyOf(address));
/// int error = c.connectTo(fd, c.SocketAddress.encode(address, port));
/// if (error != 0) print(c.errorText(error));
/// ```
abstract final class SocketAddress {
  /// `sizeof(sun_path)`
  static final int _maxPath = c.isMac ? 104 : 108;

  /// The bytes for `connectTo` and `bindTo`. A Unix socket has no port. An
  /// [OSError] when the path of a Unix socket is too long.
  static Uint8List encode(InternetAddress address, int port) {
    if (address.type == InternetAddressType.unix) {
      return _encodePath(address.address);
    }
    bool v6 = address.type == InternetAddressType.IPv6;
    Uint8List out = Uint8List(v6 ? 28 : 16)
      ..setAll(v6 ? 8 : 4, address.rawAddress);
    ByteData d = ByteData.sublistView(out);
    c.setFamily(d, familyOf(address), out.length);
    d.setUint16(2, port);
    if (v6) {
      int scope = address.address.indexOf('%');
      if (scope > 0) {
        d.setUint32(
          24,
          c.interfaceIndex(address.address.substring(scope + 1)),
          Endian.host,
        );
      }
    }
    return out;
  }

  static Uint8List _encodePath(String path) {
    Uint8List name = utf8.encode(path);
    if (name.length >= _maxPath) {
      throw const OSError(
        'The length of path exceeds the limit. Check out man 7 unix page',
      );
    }
    // Linux: a name that starts with @ is no file. Its first byte is 0, and
    // it has no 0 at the end.
    bool abstract = c.isLinux && path.startsWith('@');
    Uint8List out = Uint8List(2 + name.length + (abstract ? 0 : 1))
      ..setAll(2, name);
    if (abstract) out[2] = 0;
    c.setFamily(ByteData.sublistView(out), c.afUnix, out.length);
    return out;
  }

  /// The family for a new socket.
  static int familyOf(InternetAddress address) => switch (address.type) {
    InternetAddressType.IPv4 => c.afInet,
    InternetAddressType.unix => c.afUnix,
    _ => c.afInet6,
  };

  /// The port of [sockaddr], 0 for a Unix socket.
  static int portOf(Uint8List sockaddr) =>
      sockaddr.length < 16 || c.familyOf(sockaddr) == c.afUnix
      ? 0
      : sockaddr[2] << 8 | sockaddr[3];

  /// The address of [sockaddr], eg. from `localName`.
  static InternetAddress decode(Uint8List sockaddr) {
    // a Unix client with no name: only the family, or nothing
    if (sockaddr.length < 16 || c.familyOf(sockaddr) == c.afUnix) {
      int end = 2;
      while (end < sockaddr.length && sockaddr[end] != 0) {
        end++;
      }
      return InternetAddress(
        end <= 2
            ? ''
            : utf8.decode(
                Uint8List.sublistView(sockaddr, 2, end),
                allowMalformed: true,
              ),
        type: InternetAddressType.unix,
      );
    }
    if (c.familyOf(sockaddr) == c.afInet) {
      return InternetAddress.fromRawAddress(sockaddr.sublist(4, 8));
    }
    InternetAddress address = InternetAddress.fromRawAddress(
      sockaddr.sublist(8, 24),
    );
    int scope = ByteData.sublistView(sockaddr).getUint32(24, Endian.host);
    return scope == 0
        ? address
        : InternetAddress.tryParse('${address.address}%$scope') ?? address;
  }
}

/// The [OSError] of an error code of the OS.
OSError osError(int code) => OSError(c.errorText(code), code);
