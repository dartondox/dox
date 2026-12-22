# dox_io

Non-blocking sockets and HPACK for the Dox packages.

[![pub package](https://img.shields.io/pub/v/dox_io.svg)](https://pub.dev/packages/dox_io)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](https://github.com/dartondox/dox/blob/main/LICENSE)

Part of [Dox](https://dartondox.dev), a web backend framework for Dart.

This package is for the Dox packages. Its API can change in each version. In an app, use `dart:io`.

## Libraries

- `package:dox_io/poller.dart`: `Poller` tells you which sockets are ready. It uses epoll on Linux, kqueue on macOS and WSAPoll on Windows.
- `package:dox_io/waker.dart`: `Waker` wakes an idle isolate when a socket is ready.
- `package:dox_io/open_fds.dart`: `OpenFds` lists the sockets that the helper must close when an isolate stops with an error.
- `package:dox_io/libc.dart`: the socket and file calls of the operating system.
- `package:dox_io/hpack.dart`: HPACK, the header compression of HTTP/2. The other libraries do not use it.

All the code is Dart code that calls the operating system through `dart:ffi`. There is no native library to install.

## License

MIT
