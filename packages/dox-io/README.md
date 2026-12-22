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

`Socket`, `ServerSocket`, `RawSocket` and `RawServerSocket` are the classes of this package. All other parts are the code of `dart:io`. The sockets operate on Linux, macOS and Windows.

### What is different

- You can give a `Socket` or a `RawSocket` of this package to code that asks for one of `dart:io`. You cannot do the opposite.
- `SecureSocket.secure` and `SecureSocket.secureServer` of `dart:io` do not accept a `Socket` of this package. `SecureSocket.connect` and `SecureServerSocket.bind` operate as before.
- `HttpServer.listenOn` does not accept a `ServerSocket` of this package. If you use `IOOverrides`, it must supply a `ServerSocket` of `dart:io`.
- `RawSocket.startConnect` gives a `RawConnectionTask`. It has the same members as `ConnectionTask`.
- With `shared: true`, a new client goes to the first isolate that accepts it. `dart:io` gives the clients to the isolates in turn. On Windows, you cannot share a Unix socket.
- If an isolate stops and does not close its Unix socket, the socket file stays on the disk.

## Libraries for the Dox packages

These libraries are only for the Dox packages. Their API can change in each version.

- `package:dox_io/poller.dart`: `Poller` tells you which sockets are ready. It uses epoll on Linux, kqueue on macOS and WSAPoll on Windows.
- `package:dox_io/waker.dart`: `Waker` wakes an idle isolate when a socket is ready.
- `package:dox_io/listener.dart`: one listening socket for some isolates of a process.
- `package:dox_io/open_fds.dart`: `OpenFds` lists the sockets that the helper must close when an isolate stops with an error.
- `package:dox_io/libc.dart`: the socket and file calls of the operating system.
- `package:dox_io/hpack.dart`: HPACK, the header compression of HTTP/2. The other libraries do not use it.

All the code is Dart code that calls the operating system through `dart:ffi`. There is no native library to install.

## License

MIT. Some files come from the Dart SDK. The `LICENSE` file has the BSD license of the SDK.
