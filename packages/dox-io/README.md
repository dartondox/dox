# dox_io

Sockets with the API of `dart:io`, and HPACK, for the Dox packages.

[![pub package](https://img.shields.io/pub/v/dox_io.svg)](https://pub.dev/packages/dox_io)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](https://github.com/dartondox/dox/blob/main/LICENSE)

Part of [Dox](https://dartondox.dev), a web backend framework for Dart.

## Use it in place of dart:io

Change the import. The code stays the same:

```dart
// before: import 'dart:io';
import 'package:dox_io/dox_io.dart';

Future<void> main() async {
  ServerSocket server = await ServerSocket.bind('127.0.0.1', 0);
  server.listen((Socket client) => client.addStream(client));
  Socket socket = await Socket.connect('127.0.0.1', server.port);
  socket.write('hello');
}
```

`Socket`, `ServerSocket`, `RawSocket` and `RawServerSocket` are the classes of this package. The secure sockets and `SecurityContext` also are. All other parts are the code of `dart:io`. The sockets operate on Linux, macOS and Windows.

### What is different

- You can give a `Socket`, a `SecureSocket` or a `SecurityContext` of this package to code that asks for one of `dart:io`. You cannot do the opposite.
- `HttpServer.listenOn` does not accept a `ServerSocket` of this package. If you use `IOOverrides`, it must supply a `ServerSocket` of `dart:io`.
- `RawSocket.startConnect` gives a `RawConnectionTask`, and `RawSecureSocket.startConnect` gives a `RawSecureConnectionTask`. They have the same members as `ConnectionTask`.
- With `shared: true`, a new client goes to the first isolate that accepts it. `dart:io` gives the clients to the isolates in turn.
- If an isolate stops and does not close its Unix socket, the socket file stays on the disk.

### What is different with TLS

- Use the `SecurityContext` of this package. For a context that `dart:io` made, the secure sockets throw an `ArgumentError`.
- Keep the type `SecurityContext` of this package when you add certificates. If you use the type of `dart:io`, the secure sockets do not get the certificate. They then trust less, not more.
- `SecureSocket.secure` of `dart:io` does not accept a `Socket` of this package. `SecureSocket.secure` of this package accepts the two types. A socket that `dart:io` made uses the TLS of `dart:io`.
- When a secure socket closes, it sends the TLS message `close_notify`. `dart:io` does not send it.
- `SecurityContext.defaultContext` trusts the root certificates of the system. On Linux it reads the same files as `dart:io`. If there are none, it uses the root certificates of Mozilla in the library. On Windows it reads only the `ROOT` store.
- `close_notify` is data. If the other side closed its socket fully just before, its system can answer with a reset. Then you get a `SocketException`, and the part of the answer that did not arrive is lost. `dart:io` has no reset here. If the end of the other side arrived before your `close()`, all its data arrives and there is no error.
- On macOS, a context without the roots of the system uses the check of BoringSSL. It accepts an RSA key of 1024 bits, and a certificate that has its name only in the common name. It has no limit for the life of a certificate. `dart:io` refuses these certificates on macOS, but not on Linux.
- The type of an error is the same as in `dart:io`. The text can be different.

As in `dart:io`, a connection that stops with no `close_notify` looks like a usual end. An attacker in the network can cut the data in this way. If the end of your data is the end of the connection, send the length of the data too.

## Libraries for the Dox packages

These libraries are only for the Dox packages. Their API can change in each version.

- `package:dox_io/poller.dart`: `Poller` tells you which sockets are ready. It uses epoll on Linux, kqueue on macOS and WSAPoll on Windows.
- `package:dox_io/waker.dart`: `Waker` wakes an idle isolate when a socket is ready.
- `package:dox_io/listener.dart`: one listening socket for some isolates of a process.
- `package:dox_io/open_fds.dart`: `OpenFds` lists the sockets that the helper must close when an isolate stops with an error.
- `package:dox_io/libc.dart`: the socket and file calls of the operating system.
- `package:dox_io/tls.dart`: TLS for servers and clients. It does not use a socket: you give it the received records, and it gives you the records to send. `Rsa.encrypt` encrypts a short secret with an RSA public key.
- `package:dox_io/pool.dart`: one pool of database connections for all isolates of a process. The Dox database drivers use it.
- `package:dox_io/hpack.dart`: HPACK, the header compression of HTTP/2. The other libraries do not use it.

The socket code is Dart code that calls the operating system through `dart:ffi`. Only TLS uses a native library.

## The TLS library

TLS uses a small native library, `libdox_tls`. The library contains BoringSSL, the root certificates of Mozilla, and libdeflate for the gzip of `dox_http_server`.

The build hook gets the library. It uses the first source that is available:

1. The file in the `lib_path` user define of `dox_io`:

   ```yaml
   # the root pubspec.yaml
   hooks:
     user_defines:
       dox_io:
         lib_path: /path/to/libdox_tls.so
   ```

2. A local build in `build/tls/` of the package. To make it, run `tool/build_tls.sh`, or `tool/build_tls.ps1` on Windows.
3. The library from the GitHub release. The hook makes sure that its SHA-256 is correct.

If there is no library, the build continues. Then the first use of TLS throws a `TlsException`. Sockets without TLS operate as before.

## License

MIT. Some files come from the Dart SDK. The `LICENSE` file has the BSD license of the SDK. The `THIRD_PARTY_NOTICES` file has the licenses of the projects in the TLS library.
